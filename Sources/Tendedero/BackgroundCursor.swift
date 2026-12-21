import AppKit

// Private but long stable, like the calls in FullScreen.swift.
@_silgen_name("CGSMainConnectionID")
private func CGSMainConnectionID() -> Int32

@_silgen_name("CGSSetConnectionProperty")
private func CGSSetConnectionProperty(_ connection: Int32, _ target: Int32,
                                      _ key: CFString, _ value: CFTypeRef) -> Int32

/// Lets non-activating panels update the pointer cursor while another app is
/// in front. WindowServer drops background cursor changes unless enabled once
/// on the main connection.
@MainActor
enum BackgroundCursor {
    private(set) static var hasAttempted = false
    private(set) static var lastStatus: CGError?

    static var isEnabled: Bool {
        lastStatus == .success
    }

    @discardableResult
    static func enable() -> Bool {
        if hasAttempted {
            return isEnabled
        }
        hasAttempted = true
        let connection = CGSMainConnectionID()
        let rawStatus = CGSSetConnectionProperty(
            connection,
            connection,
            "SetsCursorInBackground" as CFString,
            kCFBooleanTrue
        )
        lastStatus = CGError(rawValue: rawStatus)
        return isEnabled
    }
}
