import Foundation

/// A per-user LaunchAgent is used instead of SMAppService because the app can be
/// installed anywhere (Homebrew prefix, ~/Applications) and is ad-hoc signed.
enum LoginItem {
    static let label = "dev.lucascarvalho.BatteryWidget"

    static var plistURL: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/LaunchAgents/\(label).plist")
    }

    static var isEnabled: Bool {
        FileManager.default.fileExists(atPath: plistURL.path)
    }

    static func setEnabled(_ enabled: Bool) {
        if enabled {
            writePlist()
        } else {
            removePlist()
        }
    }

    /// Rewrites the plist when the executable moved (for example after
    /// `brew upgrade`). It deliberately does not reload launchd: booting the
    /// job out would terminate this very process.
    static func refreshIfEnabled() {
        guard isEnabled, let executable = Bundle.main.executablePath else { return }
        if readExecutablePath() != executable {
            writePlist(executable: executable)
        }
    }

    private static func writePlist(executable: String? = nil) {
        guard let executable = executable ?? Bundle.main.executablePath else { return }

        try? FileManager.default.createDirectory(
            at: plistURL.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )

        let plist: [String: Any] = [
            "Label": label,
            "ProgramArguments": [executable],
            "RunAtLoad": true,
            "KeepAlive": false,
            "ProcessType": "Interactive",
            "LimitLoadToSessionType": "Aqua"
        ]

        guard let data = try? PropertyListSerialization.data(
            fromPropertyList: plist,
            format: .xml,
            options: 0
        ) else {
            return
        }

        try? data.write(to: plistURL, options: .atomic)
    }

    private static func readExecutablePath() -> String? {
        guard let data = try? Data(contentsOf: plistURL),
              let plist = try? PropertyListSerialization.propertyList(
                  from: data,
                  options: [],
                  format: nil
              ) as? [String: Any],
              let arguments = plist["ProgramArguments"] as? [String]
        else {
            return nil
        }
        return arguments.first
    }

    private static func removePlist() {
        try? FileManager.default.removeItem(at: plistURL)
    }
}
