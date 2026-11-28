import Foundation

enum FinderResult {
    case file(URL)
    case nothing
    case notAllowed
    case failed(String)
}

/// Asks Finder for the selected file. Call on the main thread.
enum FinderSelection {
    private static let source = """
    tell application "Finder"
        set chosen to selection
        if chosen is {} then return ""
        return POSIX path of ((item 1 of chosen) as alias)
    end tell
    """

    private static let notAllowedError = -1743

    static func ask() -> FinderResult {
        guard let script = NSAppleScript(source: source) else {
            return .failed("Finder did not answer.")
        }
        var error: NSDictionary?
        let answer = script.executeAndReturnError(&error)
        if let error = error {
            if error[NSAppleScript.errorNumber] as? Int == notAllowedError {
                return .notAllowed
            }
            return .failed(error[NSAppleScript.errorMessage] as? String ?? "Finder did not answer.")
        }
        guard let path = answer.stringValue, !path.isEmpty else {
            return .nothing
        }
        return .file(URL(fileURLWithPath: path))
    }
}
