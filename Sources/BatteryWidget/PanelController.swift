import AppKit
import Combine
import SwiftUI

final class FloatingPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
}

@MainActor
final class PanelController {
    static let autosaveName = "BatteryWidgetPanel"

    private let panel: FloatingPanel
    private let settings: AppSettings
    private var cancellables = Set<AnyCancellable>()

    init(store: DeviceStore, settings: AppSettings, actions: PanelActions) {
        self.settings = settings

        let panel = FloatingPanel(
            contentRect: NSRect(origin: .zero, size: settings.panelSize.size),
            styleMask: [.borderless, .nonactivatingPanel, .resizable],
            backing: .buffered,
            defer: false
        )
        panel.isFloatingPanel = true
        panel.level = settings.alwaysOnTop ? .floating : .normal
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.isMovableByWindowBackground = true
        panel.hidesOnDeactivate = false
        panel.becomesKeyOnlyIfNeeded = true
        panel.animationBehavior = .utilityWindow
        panel.isReleasedWhenClosed = false
        panel.contentMinSize = NSSize(width: 320, height: 420)
        panel.alphaValue = settings.panelOpacity

        let hosting = NSHostingView(rootView: PanelView(store: store, actions: actions))
        hosting.autoresizingMask = [.width, .height]
        panel.contentView = hosting
        panel.setFrameAutosaveName(Self.autosaveName)

        self.panel = panel

        restoreFrame()
        observeSettings()
    }

    var isVisible: Bool { panel.isVisible }

    func show() {
        clampToScreen()
        panel.orderFrontRegardless()
    }

    func hide() {
        panel.orderOut(nil)
    }

    func toggle() {
        if panel.isVisible {
            hide()
        } else {
            show()
        }
    }

    private func restoreFrame() {
        if !panel.setFrameUsingName(Self.autosaveName), let screen = NSScreen.main {
            let size = settings.panelSize.size
            let visible = screen.visibleFrame
            let origin = NSPoint(
                x: visible.maxX - size.width - 24,
                y: visible.maxY - size.height - 24
            )
            panel.setFrame(NSRect(origin: origin, size: size), display: false)
        }
        clampToScreen()
    }

    /// Keeps at least part of the panel on a connected screen after display
    /// changes or when a saved frame is no longer reachable.
    private func clampToScreen() {
        let frame = panel.frame
        guard !NSScreen.screens.contains(where: { $0.visibleFrame.intersects(frame) }) else {
            return
        }
        guard let target = NSScreen.main?.visibleFrame ?? NSScreen.screens.first?.visibleFrame else {
            return
        }

        let size = NSSize(
            width: min(frame.width, target.width),
            height: min(frame.height, target.height)
        )
        let origin = NSPoint(
            x: target.midX - size.width / 2,
            y: target.midY - size.height / 2
        )
        panel.setFrame(NSRect(origin: origin, size: size), display: true)
    }

    private func observeSettings() {
        settings.$alwaysOnTop
            .sink { [weak self] value in
                Task { @MainActor in
                    self?.panel.level = value ? .floating : .normal
                }
            }
            .store(in: &cancellables)

        settings.$panelOpacity
            .sink { [weak self] value in
                Task { @MainActor in
                    self?.panel.alphaValue = value
                }
            }
            .store(in: &cancellables)

        settings.$panelSize
            .dropFirst()
            .sink { [weak self] size in
                Task { @MainActor in
                    self?.apply(size: size)
                }
            }
            .store(in: &cancellables)
    }

    private func apply(size: PanelSize) {
        let newSize = size.size
        let frame = panel.frame
        // Anchor the top-left corner so the panel does not jump around.
        let origin = NSPoint(x: frame.minX, y: frame.maxY - newSize.height)
        panel.setFrame(NSRect(origin: origin, size: newSize), display: true, animate: true)
        clampToScreen()
    }
}
