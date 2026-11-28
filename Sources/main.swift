import AppKit

// The command-line modes do one job and exit. Anything else starts the app.
let args = CommandLine.arguments
if args.count == 4, args[1] == "--check" {
    exit(Checks.runCheck(audio: args[2], png: args[3], scale: .logarithmic))
}
if args.count == 5, args[1] == "--check", args[4] == "linear" {
    exit(Checks.runCheck(audio: args[2], png: args[3], scale: .linear))
}
if args.count == 3, args[1] == "--icon" {
    exit(Checks.writeIcons(folder: args[2]))
}

let app = NSApplication.shared
let delegate = AppDelegate()    // a global, so it lives as long as the app
app.delegate = delegate
app.setActivationPolicy(.accessory)
app.run()
