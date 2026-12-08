import Foundation

/// Actions the panel and menu bar can trigger. All of them run on the main
/// actor, because they drive AppKit windows.
struct PanelActions {
    var refresh: @MainActor () -> Void
    var signIn: @MainActor () -> Void
    var signOut: @MainActor () -> Void
    var openSettings: @MainActor () -> Void
    var togglePanel: @MainActor () -> Void
    var hidePanel: @MainActor () -> Void
}
