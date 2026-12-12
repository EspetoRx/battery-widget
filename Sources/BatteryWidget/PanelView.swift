import AppKit
import BatteryWidgetCore
import MapKit
import SwiftUI

struct PanelView: View {
    @ObservedObject var store: DeviceStore
    let actions: PanelActions

    @State private var camera: MapCameraPosition = .automatic
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider().opacity(0.4)
            content
            if let error = store.errorMessage {
                errorBanner(error)
            }
            Divider().opacity(0.4)
            footer
        }
        .frame(minWidth: 320, minHeight: 420)
        .background(VisualEffectView(material: .hudWindow, blendingMode: .behindWindow))
        .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.12), lineWidth: 1)
        )
    }

    // MARK: - Header

    private var header: some View {
        HStack(spacing: 8) {
            HStack(spacing: 8) {
                Image(systemName: "battery.75percent")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(.tint)
                VStack(alignment: .leading, spacing: 1) {
                    Text("BatteryWidget")
                        .font(.system(size: 12, weight: .semibold))
                    Text(subtitle)
                        .font(.system(size: 9))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }
            .background(WindowDragArea())
            .help(Text(NSLocalizedString("Drag to move the panel", comment: "Panel drag help")))

            Spacer(minLength: 4)

            if store.needsLogin {
                Button {
                    actions.signIn()
                } label: {
                    Text("Sign in")
                        .font(.system(size: 11, weight: .medium))
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
            }

            iconButton("arrow.clockwise", help: "Refresh") {
                Task { await store.refresh() }
            }
            .disabled(store.isLoading || store.needsLogin)
            .opacity(store.needsLogin ? 0.35 : 1)

            iconButton("gearshape", help: "Settings") {
                actions.openSettings()
            }

            iconButton("xmark", help: "Hide Panel") {
                actions.hidePanel()
            }
        }
        .padding(.horizontal, 12)
        .padding(.top, 10)
        .padding(.bottom, 8)
    }

    private var subtitle: String {
        if let account = store.accountName, !account.isEmpty {
            return Formatting.maskedAccount(account)
        }
        return store.needsLogin
            ? NSLocalizedString("Not signed in", comment: "Account state")
            : NSLocalizedString("Apple Account", comment: "Account state")
    }

    private func iconButton(
        _ systemName: String,
        help: String,
        action: @escaping @MainActor () -> Void
    ) -> some View {
        Button {
            action()
        } label: {
            Image(systemName: systemName)
                .font(.system(size: 11, weight: .medium))
                .frame(width: 22, height: 22)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .foregroundStyle(.secondary)
        .help(Text(NSLocalizedString(help, comment: "Button help")))
    }

    // MARK: - Content

    @ViewBuilder
    private var content: some View {
        if store.needsLogin {
            signInState
        } else if store.devices.isEmpty {
            if store.isLoading {
                loadingState
            } else {
                emptyState
            }
        } else {
            VStack(spacing: 0) {
                deviceList
                if !store.devicesWithLocation.isEmpty {
                    mapSection
                }
                if let device = store.selectedDevice ?? store.devices.first {
                    detailSection(for: device)
                }
            }
        }
    }

    private var groupedKinds: [DeviceKind] {
        DeviceKind.allCases.filter { kind in
            store.devices.contains { $0.kind == kind }
        }
    }

    private func devices(for kind: DeviceKind) -> [AppleDevice] {
        store.devices
            .filter { $0.kind == kind }
            .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    private var deviceList: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 1, pinnedViews: [.sectionHeaders]) {
                ForEach(groupedKinds, id: \.self) { kind in
                    Section {
                        ForEach(devices(for: kind)) { device in
                            deviceRow(device)
                        }
                    } header: {
                        Text(kind.localizedTitle)
                            .font(.system(size: 9, weight: .semibold))
                            .foregroundStyle(.secondary)
                            .textCase(.uppercase)
                            .padding(.horizontal, 12)
                            .padding(.top, 6)
                            .padding(.bottom, 2)
                    }
                }
            }
            .padding(.vertical, 4)
        }
        .frame(maxHeight: .infinity)
    }

    private func deviceRow(_ device: AppleDevice) -> some View {
        let isSelected = store.selectedDeviceID == device.id

        return Button {
            store.selectedDeviceID = device.id
        } label: {
            HStack(spacing: 10) {
                Image(systemName: device.kind.symbolName)
                    .font(.system(size: 14))
                    .foregroundStyle(.secondary)
                    .frame(width: 20)

                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 5) {
                        Text(device.name)
                            .font(.system(size: 11, weight: .semibold))
                            .lineLimit(1)
                        if device.isCurrentDevice {
                            Text("This Mac")
                                .font(.system(size: 8, weight: .medium))
                                .padding(.horizontal, 4)
                                .padding(.vertical, 1)
                                .background(Capsule().fill(Color.accentColor.opacity(0.16)))
                                .foregroundStyle(Color.accentColor)
                        }
                    }
                    Text(Formatting.locationLine(device))
                        .font(.system(size: 9))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }

                Spacer(minLength: 4)

                VStack(alignment: .trailing, spacing: 3) {
                    HStack(spacing: 3) {
                        if device.isCharging == true {
                            Image(systemName: "bolt.fill")
                                .font(.system(size: 8))
                                .foregroundStyle(.green)
                        }
                        Text(Formatting.batteryText(device.battery))
                            .font(.system(size: 10, weight: .medium).monospacedDigit())
                            .foregroundStyle(Formatting.batteryColor(device.battery))
                    }
                    batteryBar(device.battery)
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 6)
            .background(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(isSelected ? Color.accentColor.opacity(0.14) : Color.clear)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(
            "\(device.name), \(Formatting.batteryText(device.battery)), \(Formatting.locationLine(device))"
        )
    }

    private func batteryBar(_ battery: Int?) -> some View {
        ZStack(alignment: .leading) {
            Capsule()
                .fill(Color.primary.opacity(0.12))
                .frame(width: 34, height: 3)
            if let battery {
                Capsule()
                    .fill(Formatting.batteryColor(battery))
                    .frame(width: max(2, 34 * CGFloat(battery) / 100), height: 3)
            }
        }
    }

    // MARK: - Map

    private var focusedDevice: AppleDevice? {
        if let selected = store.selectedDevice, selected.location != nil {
            return selected
        }
        return store.devicesWithLocation.first
    }

    private var mapSection: some View {
        Map(position: $camera, interactionModes: [.pan, .zoom]) {
            ForEach(store.devicesWithLocation) { device in
                if let location = device.location {
                    Annotation(
                        device.name,
                        coordinate: CLLocationCoordinate2D(
                            latitude: location.latitude,
                            longitude: location.longitude
                        )
                    ) {
                        mapAnnotation(for: device)
                    }
                    .annotationTitles(.hidden)
                }
            }
        }
        .mapStyle(.standard(elevation: .flat))
        .frame(height: 168)
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.10), lineWidth: 1)
        )
        .padding(.horizontal, 10)
        .padding(.bottom, 8)
        .onAppear { centerOnFocusedDevice(animated: false) }
        .onChange(of: store.selectedDeviceID) { _, _ in
            centerOnFocusedDevice(animated: true)
        }
        .onChange(of: store.snapshot?.fetchedAt) { _, _ in
            centerOnFocusedDevice(animated: false)
        }
    }

    private func mapAnnotation(for device: AppleDevice) -> some View {
        let isSelected = store.selectedDeviceID == device.id

        return ZStack {
            Circle()
                .fill(isSelected ? Color.accentColor : Color(nsColor: .windowBackgroundColor))
                .frame(width: 24, height: 24)
            Image(systemName: device.kind.symbolName)
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(isSelected ? Color.white : Color.primary)
        }
        .overlay(Circle().strokeBorder(Color.white.opacity(0.65), lineWidth: 1))
        .shadow(radius: 2)
        .onTapGesture {
            store.selectedDeviceID = device.id
        }
    }

    private func centerOnFocusedDevice(animated: Bool) {
        guard let device = focusedDevice, let location = device.location else { return }
        let region = MKCoordinateRegion(
            center: CLLocationCoordinate2D(
                latitude: location.latitude,
                longitude: location.longitude
            ),
            span: MKCoordinateSpan(latitudeDelta: 0.015, longitudeDelta: 0.015)
        )
        if animated && !reduceMotion {
            withAnimation(.easeInOut(duration: 0.3)) {
                camera = .region(region)
            }
        } else {
            camera = .region(region)
        }
    }

    private func detailSection(for device: AppleDevice) -> some View {
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: device.kind.symbolName)
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
                .frame(width: 18)

            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 5) {
                    Text(device.name)
                        .font(.system(size: 11, weight: .semibold))
                        .lineLimit(1)
                    if device.isCurrentDevice {
                        Text("This Mac")
                            .font(.system(size: 8, weight: .medium))
                            .padding(.horizontal, 4)
                            .padding(.vertical, 1)
                            .background(Capsule().fill(Color.accentColor.opacity(0.16)))
                            .foregroundStyle(Color.accentColor)
                    }
                }
                Text(Formatting.detailLine(device))
                    .font(.system(size: 9))
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
            }

            Spacer(minLength: 4)

            if let location = device.location {
                Button {
                    openInMaps(location)
                } label: {
                    Image(systemName: "map")
                        .font(.system(size: 11, weight: .medium))
                }
                .buttonStyle(.plain)
                .foregroundStyle(.secondary)
                .help(Text(NSLocalizedString("Open in Maps", comment: "Open location in Apple Maps")))
            }
        }
        .padding(.horizontal, 12)
        .padding(.bottom, 8)
    }

    private func openInMaps(_ location: DeviceLocation) {
        var components = URLComponents(string: "https://maps.apple.com/")
        components?.queryItems = [
            URLQueryItem(
                name: "ll",
                value: "\(location.latitude),\(location.longitude)"
            ),
            URLQueryItem(
                name: "q",
                value: NSLocalizedString("Device location", comment: "Maps pin title")
            )
        ]
        if let url = components?.url {
            NSWorkspace.shared.open(url)
        }
    }

    // MARK: - States

    private var signInState: some View {
        VStack(spacing: 10) {
            Spacer()
            Image(
                systemName: store.loginThresholdReached
                    ? "exclamationmark.lock"
                    : "person.crop.circle.badge.questionmark"
            )
                .font(.system(size: 38, weight: .light))
                .foregroundStyle(store.loginThresholdReached ? Color.orange : Color.secondary)
            Text(
                store.loginThresholdReached
                    ? NSLocalizedString(
                        "Automatic sign-in limit reached",
                        comment: "Sign-in threshold reached title"
                    )
                    : NSLocalizedString(
                        "Sign in to your Apple Account",
                        comment: "Sign-in prompt title"
                    )
            )
                .font(.system(size: 13, weight: .semibold))
                .multilineTextAlignment(.center)
            Text(
                store.loginThresholdReached
                    ? NSLocalizedString(
                        "Maximum automatic sign-in attempts reached for this account. Sign in manually to continue and reset the limit.",
                        comment: "Sign-in threshold reached message"
                    )
                    : NSLocalizedString(
                        "BatteryWidget reads battery and location from Find My. Your password is entered on Apple's website and never seen by this app.",
                        comment: "Sign-in prompt description"
                    )
            )
            .font(.system(size: 10))
            .foregroundStyle(.secondary)
            .multilineTextAlignment(.center)
            .fixedSize(horizontal: false, vertical: true)
            Button {
                actions.signIn()
            } label: {
                Text("Sign in")
                    .font(.system(size: 11, weight: .medium))
                    .padding(.horizontal, 10)
            }
            .buttonStyle(.borderedProminent)
            Spacer()
        }
        .padding(.horizontal, 24)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var loadingState: some View {
        VStack(spacing: 10) {
            Spacer()
            ProgressView()
            Text("Loading devices…")
                .font(.system(size: 10))
                .foregroundStyle(.secondary)
            Spacer()
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var emptyState: some View {
        VStack(spacing: 10) {
            Spacer()
            Image(systemName: "laptopcomputer.and.iphone")
                .font(.system(size: 34, weight: .light))
                .foregroundStyle(.secondary)
            Text("No devices found")
                .font(.system(size: 13, weight: .semibold))
            Text("Sign in with the Apple Account that has your devices, then refresh.")
                .font(.system(size: 10))
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
            Button {
                actions.refresh()
            } label: {
                Text("Refresh")
                    .font(.system(size: 11, weight: .medium))
            }
            .buttonStyle(.bordered)
            Spacer()
        }
        .padding(.horizontal, 24)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func errorBanner(_ message: String) -> some View {
        HStack(spacing: 6) {
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.system(size: 9))
                .foregroundStyle(.orange)
            Text(message)
                .font(.system(size: 9))
                .foregroundStyle(.secondary)
                .lineLimit(2)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 5)
        .background(Color.orange.opacity(0.08))
    }

    private var footer: some View {
        HStack(spacing: 6) {
            if store.isLoading {
                ProgressView()
                    .controlSize(.small)
                    .scaleEffect(0.7)
                    .frame(width: 12, height: 12)
            }
            Text(Formatting.updatedText(store.snapshot?.fetchedAt))
                .font(.system(size: 9))
                .foregroundStyle(.secondary)
            Spacer(minLength: 4)
            if !store.needsLogin {
                Button {
                    Task { await store.refresh() }
                } label: {
                    Label("Refresh", systemImage: "arrow.clockwise")
                        .font(.system(size: 9, weight: .medium))
                }
                .buttonStyle(.plain)
                .foregroundStyle(.secondary)
                .disabled(store.isLoading)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 7)
    }
}

/// A small AppKit view that lets the borderless panel be dragged by its header.
struct WindowDragArea: NSViewRepresentable {
    func makeNSView(context: Context) -> NSView {
        DragView()
    }

    func updateNSView(_ nsView: NSView, context: Context) {}

    final class DragView: NSView {
        override var mouseDownCanMoveWindow: Bool { true }

        override func mouseDown(with event: NSEvent) {
            window?.performDrag(with: event)
        }
    }
}
