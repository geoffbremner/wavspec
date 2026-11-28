"""Claude Code interface — the factory's coding agent.

Runs `claude -p --output-format stream-json --verbose` and tails its JSONL
stdout line by line, forwarding each event to a callback WHILE the agent works,
so the trace shows tool calls mid-run. AgentRequest in, AgentResult out:
prompts, envelopes, gates, permissions and the trace never see the CLI.

Sessions: Claude Code wants a UUID, SSSF mints readable ids, so the UUID is
derived from the SSSF id (uuid5) — same SSSF id, same Claude session, same
context window. Claude Code's `--session-id` only CREATES a session;
`--resume` continues one. A marker file in `session_dir` records that
the session was created, so the next send in the phase (JSON fix, gate
correction) resumes instead of colliding.

Isolation: the agent is told who it is by the system prompt the roster gives
it, not by the operator's own Claude Code setup. So user/project settings
(hooks, CLAUDE.md-driven rules) and MCP servers are not loaded. Permission
prompts are bypassed because nobody is there to answer them — what an agent
may change is enforced after the fact by permissions.py.
"""

from __future__ import annotations

import json
import os
import subprocess
import sys
import time
import uuid
from pathlib import Path
from typing import Callable, Optional

from .data_types import AgentRequest, AgentResult
from .utils import now_iso, operator_env

CLAUDE_CODE_PATH = os.environ.get("CLAUDE_CODE_PATH", "claude")

RESULT_SNIPPET_CHARS = 20_000
ARG_VALUE_CHARS = 20_000
LABEL_CHARS = 80
PRIMARY_ARGS = ("command", "file_path", "path", "pattern", "query", "url", "prompt")

# The roster writes tools in lowercase; Claude Code's names are capitalized.
# `find` and `ls` both become Glob (Claude Code has no ls tool; Bash covers
# the rest). `subagent` is Claude Code's built-in Agent tool.
TOOL_NAMES = {
    "read": "Read", "bash": "Bash", "edit": "Edit", "write": "Write",
    "grep": "Grep", "find": "Glob", "ls": "Glob", "subagent": "Agent",
}

# SSSF thinking levels -> Claude Code --effort. Claude Code has no "off", so
# the bottom three all land on its lowest setting.
EFFORT = {"off": "low", "minimal": "low", "low": "low", "medium": "medium",
          "high": "high", "xhigh": "xhigh", "max": "max"}

SESSION_NAMESPACE = uuid.UUID("5a3f3c1e-55f0-4c6b-9d1e-73f5f2a0c0de")

_api_key_warned = False


def _warn_if_api_key(source: Optional[str]) -> None:
    """Say so, once per ADW, when Claude Code bills an API key instead of the
    login. Its init event reports `apiKeySource: "none"` on a claude.ai login,
    and the variable's name (e.g. ANTHROPIC_API_KEY) when a key is in use."""
    global _api_key_warned
    if _api_key_warned or not source or source == "none":
        return
    _api_key_warned = True
    print(f"\n⚠  Claude Code is using an API key ({source}), not your Claude login — "
          f"this run bills that key, not your subscription. Unset {source} "
          f"(shell or .env) to use the login.\n", file=sys.stderr, flush=True)


def resolve_model(pattern: str) -> tuple[str, str]:
    """`anthropic/claude-opus-5-5` or bare `claude-opus-5-5` -> ("anthropic", id).

    Claude Code serves Anthropic models only, so any other provider is a config
    error caught at validation, not a failed run halfway through a chain.
    """
    provider, _, model_id = pattern.rpartition("/")
    provider = provider or "anthropic"
    if provider != "anthropic" or not model_id:
        raise ValueError(f"model {pattern!r} is not an Anthropic model — "
                         "coding_agent claude_code runs anthropic/<model-id> only")
    return provider, model_id


def session_uuid(session_id: str) -> str:
    return str(uuid.uuid5(SESSION_NAMESPACE, session_id))


def _tools(names: list[str]) -> list[str]:
    """Map the roster's tool list onto Claude Code's, in order, once each.
    Names with no mapping pass through, so a native name (`WebFetch`) works."""
    mapped: list[str] = []
    for name in names:
        tool = TOOL_NAMES.get(name, name)
        if tool not in mapped:
            mapped.append(tool)
    return mapped


def _clip(text: str, limit: int) -> str:
    return text if len(text) <= limit else text[:limit].rstrip() + "…"


def _label(tool: str, args: dict) -> str:
    value = next((args[key] for key in PRIMARY_ARGS
                  if isinstance(args.get(key), str) and args[key].strip()), "")
    if not value:
        value = next((v for v in args.values() if isinstance(v, str) and v.strip()), "")
    value = " ".join(str(value).split())
    return f"{tool}: {_clip(value, LABEL_CHARS)}" if value else tool


def _result_text(content) -> str:
    """A tool_result's content is a string or a list of content blocks."""
    if isinstance(content, str):
        return content
    return "".join(part.get("text", "") for part in content or []
                   if isinstance(part, dict) and part.get("type") == "text")


def _context_tokens(usage: dict) -> int:
    """Tokens occupying the window after a turn: everything sent plus what came back."""
    return int(sum(usage.get(part) or 0 for part in (
        "input_tokens", "cache_read_input_tokens",
        "cache_creation_input_tokens", "output_tokens")))


class ToolCallTracker:
    """Folds Claude Code's stream into ONE normalized record per completed call.

    A call is announced as a `tool_use` block in an assistant message and
    answered by a `tool_result` block in the next user message; the record is
    emitted on the answer: {tool, tool_call_id, args, ok, label, result_snippet,
    started_at, ended_at, duration_ms}.
    """

    def __init__(self) -> None:
        self._open: dict[str, dict] = {}

    def observe(self, event: dict) -> Optional[dict]:
        etype = event.get("type", "")
        content = (event.get("message") or {}).get("content") or []
        if etype == "assistant":
            for block in content:
                if isinstance(block, dict) and block.get("type") == "tool_use":
                    self._open[str(block.get("id"))] = {
                        "tool": block.get("name") or "tool",
                        "args": block.get("input") or {},
                        "started_at": now_iso(),
                        "clock": time.monotonic(),
                    }
            return None
        if etype != "user" or not isinstance(content, list):
            return None
        for block in content:
            if isinstance(block, dict) and block.get("type") == "tool_result":
                return self._close(block)
        return None

    def _close(self, block: dict) -> dict:
        call_id = str(block.get("tool_use_id") or "")
        opened = self._open.pop(call_id, {})
        tool = str(opened.get("tool") or "tool")
        args = opened.get("args") or {}
        record = {
            "tool": tool,
            "tool_call_id": call_id,
            "args": {key: _clip(value, ARG_VALUE_CHARS) if isinstance(value, str) else value
                     for key, value in args.items()},
            "ok": not block.get("is_error", False),
            "label": _label(tool, args),
        }
        result_text = _result_text(block.get("content"))
        if result_text:
            record["result_snippet"] = _clip(result_text, RESULT_SNIPPET_CHARS)
        record["ended_at"] = now_iso()
        if opened.get("clock"):
            record["duration_ms"] = int((time.monotonic() - opened["clock"]) * 1000)
        if opened.get("started_at"):
            record["started_at"] = opened["started_at"]
        return record


def run(request: AgentRequest, on_event: Optional[Callable[[dict], None]] = None,
        on_spawn: Optional[Callable[[int], None]] = None,
        on_exit: Optional[Callable[[int], None]] = None) -> AgentResult:
    """Run one non-interactive Claude Code turn.

    `on_spawn(pid)` and `on_exit(pid)` bracket the child process so the caller
    can record it as killable.
    """
    _, model_id = resolve_model(request.model)
    session = session_uuid(request.session_id)
    marker = Path(request.session_dir) / f"{session}.started"
    marker.parent.mkdir(parents=True, exist_ok=True)

    cmd = [
        CLAUDE_CODE_PATH, "-p", "--output-format", "stream-json", "--verbose",
        "--model", model_id,
        "--effort", EFFORT.get(request.thinking, "medium"),
        "--permission-mode", "bypassPermissions",
        "--setting-sources", "",
        "--strict-mcp-config",
    ]
    if marker.exists():
        cmd += ["--resume", session]
    else:
        cmd += ["--session-id", session, "--system-prompt", request.system_prompt]
    if request.tools is not None:
        cmd += ["--tools", ",".join(_tools(request.tools))]
    cmd += ["--", request.prompt]    # --tools is variadic: without `--` it eats the prompt

    raw_path = Path(request.raw_output_path)
    raw_path.parent.mkdir(parents=True, exist_ok=True)

    result = AgentResult(session_id=request.session_id)
    # stdin is DEVNULL, deliberately: the prompt travels in argv, and an
    # inherited non-TTY stdin can leave the child waiting on input that never
    # comes — a silent, total hang.
    env = operator_env()
    env.pop("CLAUDECODE", None)      # launched from inside a Claude Code session is fine
    process = subprocess.Popen(cmd, stdin=subprocess.DEVNULL,
                               stdout=subprocess.PIPE, stderr=subprocess.PIPE,
                               text=True, bufsize=1, cwd=request.cwd, env=env)
    if on_spawn:
        on_spawn(process.pid)
    final: dict = {}
    with raw_path.open("a") as raw:
        assert process.stdout is not None
        for line in process.stdout:
            raw.write(line)
            raw.flush()
            line = line.strip()
            if not line:
                continue
            try:
                event = json.loads(line)
            except json.JSONDecodeError:
                continue
            etype = event.get("type")
            if etype == "system" and event.get("subtype") == "init":
                marker.touch()           # the session exists now; later sends resume it
                _warn_if_api_key(event.get("apiKeySource"))
            elif etype == "assistant" and not event.get("parent_tool_use_id"):
                message = event.get("message") or {}
                text = "".join(part.get("text", "") for part in message.get("content") or []
                               if isinstance(part, dict) and part.get("type") == "text")
                if text:
                    result.text = text   # last top-level assistant message wins
                turn = _context_tokens(message.get("usage") or {})
                if turn:
                    result.context_tokens = turn
            elif etype == "result":
                final = event
            if on_event:
                on_event(event)

    stderr = process.stderr.read() if process.stderr else ""
    result.returncode = process.wait()
    if on_exit:
        on_exit(process.pid)

    # Usage comes once, summed for the whole invocation, on the result event.
    if final:
        if isinstance(final.get("result"), str) and final["result"]:
            result.text = final["result"]
        usage = final.get("usage") or {}
        cost = float(final.get("total_cost_usd") or 0.0)
        parts = {
            "input": usage.get("input_tokens") or 0,
            "output": usage.get("output_tokens") or 0,
            "cacheRead": usage.get("cache_read_input_tokens") or 0,
            "cacheWrite": usage.get("cache_creation_input_tokens") or 0,
            "reasoning": (usage.get("output_tokens_details") or {}).get("thinking_tokens") or 0,
            "cost": {"total": cost},  # Claude Code reports one total, not per component
        }
        total = sum(parts[key] for key in ("input", "output", "cacheRead", "cacheWrite"))
        result.usage.add_turn(parts, total)
        result.tokens = total
        result.cost = cost
        windows = [m.get("contextWindow") or 0 for m in (final.get("modelUsage") or {}).values()]
        result.context_window = max(windows, default=0)

    if result.returncode != 0 and not result.text:
        raise RuntimeError(f"claude exited {result.returncode}: {stderr.strip()[-800:]}")
    if final.get("is_error") and not result.text:
        raise RuntimeError(f"claude reported an error: {final.get('subtype')}")
    return result
