import BatteryWidgetCore
import SwiftUI

struct SettingsView: View {
    @ObservedObject var settings: AppSettings
    @ObservedObject var store: DeviceStore
    let actions: PanelActions

    var body: some View {
        Form {
            Section {
                if let account = store.accountName, !account.isEmpty {
                    LabeledContent(
                        NSLocalizedString("Signed in as", comment: "Settings account row"),
                        value: Formatting.maskedAccount(account)
                    )
                    Button(NSLocalizedString("Sign out of iCloud", comment: "Settings button")) {
                        actions.signOut()
                    }
                } else {
                    Text("Not signed in")
                        .foregroundStyle(.secondary)
                    Button(NSLocalizedString("Sign in…", comment: "Settings button")) {
                        actions.signIn()
                    }
                }

                Picker(
                    NSLocalizedString("Keep session", comment: "Session lifetime setting"),
                    selection: $settings.sessionLifetimeDays
                ) {
                    Text(NSLocalizedString("Until Apple requires", comment: "Session lifetime option")).tag(0)
                    Text(NSLocalizedString("30 days", comment: "Session lifetime option")).tag(30)
                    Text(NSLocalizedString("90 days", comment: "Session lifetime option")).tag(90)
                    Text(NSLocalizedString("180 days", comment: "Session lifetime option")).tag(180)
                    Text(NSLocalizedString("1 year", comment: "Session lifetime option")).tag(365)
                }

                Picker(
                    NSLocalizedString("Max auto-login attempts", comment: "Auto login threshold setting"),
                    selection: $settings.maxAutoLoginAttempts
                ) {
                    Text(NSLocalizedString("1 attempt", comment: "Auto-login attempts option")).tag(1)
                    Text(NSLocalizedString("3 attempts", comment: "Auto-login attempts option")).tag(3)
                    Text(NSLocalizedString("5 attempts", comment: "Auto-login attempts option")).tag(5)
                    Text(NSLocalizedString("10 attempts", comment: "Auto-login attempts option")).tag(10)
                }

                if store.loginThresholdReached {
                    Text(
                        "Automatic sign-in paused after reaching the maximum attempt threshold. Sign in again to reset."
                    )
                    .font(.system(size: 10))
                    .foregroundStyle(.orange)
                    .fixedSize(horizontal: false, vertical: true)
                } else {
                    Text(
                        "Your login stays saved across computer restarts and is renewed silently in the background up to this limit."
                    )
                    .font(.system(size: 10))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                }
            } header: {
                Text("Account")
            }

            Section {
                Picker(NSLocalizedString("Size", comment: "Panel size"), selection: $settings.panelSize) {
                    ForEach(PanelSize.allCases) { size in
                        Text(size.localizedName).tag(size)
                    }
                }
                Toggle(
                    NSLocalizedString("Always on top", comment: "Panel setting"),
                    isOn: $settings.alwaysOnTop
                )
                HStack {
                    Text("Opacity")
                    Slider(value: $settings.panelOpacity, in: 0.5...1.0, step: 0.01)
                    Text("\(Int(settings.panelOpacity * 100))%")
                        .font(.system(size: 11).monospacedDigit())
                        .foregroundStyle(.secondary)
                        .frame(width: 34, alignment: .trailing)
                }
            } header: {
                Text("Panel")
            }

            Section {
                Picker(
                    NSLocalizedString("Refresh interval", comment: "Refresh setting"),
                    selection: $settings.refreshInterval
                ) {
                    Text("1 minute").tag(60.0)
                    Text("5 minutes").tag(300.0)
                    Text("15 minutes").tag(900.0)
                    Text("30 minutes").tag(1_800.0)
                    Text("1 hour").tag(3_600.0)
                }
                if let fetchedAt = store.snapshot?.fetchedAt {
                    LabeledContent(
                        NSLocalizedString("Last update", comment: "Settings row"),
                        value: Formatting.updatedText(fetchedAt)
                    )
                }
            } header: {
                Text("Refresh")
            }

            Section {
                Toggle(
                    NSLocalizedString("Launch at login", comment: "General setting"),
                    isOn: $settings.launchAtLogin
                )
                Text("Takes effect the next time you sign in to macOS.")
                    .font(.system(size: 10))
                    .foregroundStyle(.secondary)
                LabeledContent(
                    NSLocalizedString("Version", comment: "Settings row"),
                    value: appVersion
                )
            } header: {
                Text("General")
            }

            Section {
                Text(
                    "BatteryWidget uses the Find My service that iCloud.com uses. "
                        + "It is not an official Apple API and can change or stop working at any time. "
                        + "The app has no telemetry and never sees your password."
                )
                .font(.system(size: 10))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            }
        }
        .formStyle(.grouped)
        .frame(width: 440, height: 640)
    }

    private var appVersion: String {
        let info = Bundle.main.infoDictionary
        let version = info?["CFBundleShortVersionString"] as? String ?? "1.0.0"
        let build = info?["CFBundleVersion"] as? String ?? "1"
        return "\(version) (\(build))"
    }
}
