import AppKit
import BatteryWidgetCore
import Foundation
import SwiftUI

enum Formatting {
    static func batteryText(_ value: Int?) -> String {
        guard let value else { return "—" }
        return "\(value)%"
    }

    static func batteryColor(_ value: Int?) -> Color {
        guard let value else { return .secondary }
        if value > 40 { return .green }
        if value > 20 { return .orange }
        return .red
    }

    static func nsColor(for value: Int) -> NSColor {
        if value > 40 { return .systemGreen }
        if value > 20 { return .systemYellow }
        return .systemRed
    }

    static func symbolName(for value: Int) -> String {
        switch value {
        case ..<13: return "battery.0"
        case ..<38: return "battery.25"
        case ..<63: return "battery.50"
        case ..<88: return "battery.75"
        default: return "battery.100"
        }
    }

    static func relative(_ date: Date) -> String {
        let formatter = RelativeDateTimeFormatter()
        formatter.unitsStyle = .short
        return formatter.localizedString(for: date, relativeTo: .now)
    }

    static func accuracy(_ meters: Double?) -> String? {
        guard let meters, meters.isFinite, meters > 0 else { return nil }
        if meters < 1_000 {
            return "±\(Int(meters.rounded())) m"
        }
        return String(format: "±%.1f km", meters / 1_000)
    }

    static func locationLine(_ device: AppleDevice) -> String {
        guard let location = device.location else {
            return NSLocalizedString("No location", comment: "Device has no location")
        }
        let time = relative(location.timestamp)
        return location.isOld
            ? "\(time) · \(NSLocalizedString("last known", comment: "Last known location"))"
            : time
    }

    static func detailLine(_ device: AppleDevice) -> String {
        var parts: [String] = []
        if let battery = device.battery {
            parts.append("\(battery)%")
        }
        if device.isCharging == true {
            parts.append(NSLocalizedString("Charging", comment: "Battery is charging"))
        }
        if let location = device.location {
            parts.append(relative(location.timestamp))
            if let accuracy = accuracy(location.horizontalAccuracy) {
                parts.append(accuracy)
            }
            if location.isOld {
                parts.append(NSLocalizedString("last known", comment: "Last known location"))
            }
        } else {
            parts.append(NSLocalizedString("No location", comment: "Device has no location"))
        }
        return parts.joined(separator: " · ")
    }

    static func coordinateText(_ location: DeviceLocation) -> String {
        String(format: "%.4f, %.4f", location.latitude, location.longitude)
    }

    /// Masks the local part of an Apple Account email: `lu•••@example.com`.
    static func maskedAccount(_ account: String) -> String {
        guard let at = account.firstIndex(of: "@") else { return account }
        let local = account[..<at]
        guard local.count > 3 else { return account }
        return "\(local.prefix(2))•••\(account[at...])"
    }

    static func updatedText(_ date: Date?) -> String {
        guard let date else {
            return NSLocalizedString("Never updated", comment: "Footer when no snapshot exists")
        }
        if Date().timeIntervalSince(date) < 60 {
            return NSLocalizedString("Updated just now", comment: "Footer freshness")
        }
        return String(
            format: NSLocalizedString("Updated %@", comment: "Footer freshness"),
            relative(date)
        )
    }
}

extension DeviceKind {
    var localizedTitle: String {
        switch self {
        case .mac: return NSLocalizedString("Mac", comment: "Device kind")
        case .iphone: return NSLocalizedString("iPhone", comment: "Device kind")
        case .ipad: return NSLocalizedString("iPad", comment: "Device kind")
        case .watch: return NSLocalizedString("Apple Watch", comment: "Device kind")
        case .airpods: return NSLocalizedString("AirPods", comment: "Device kind")
        case .headphones: return NSLocalizedString("Headphones", comment: "Device kind")
        case .mouse: return NSLocalizedString("Mouse", comment: "Device kind")
        case .keyboard: return NSLocalizedString("Keyboard", comment: "Device kind")
        case .trackpad: return NSLocalizedString("Trackpad", comment: "Device kind")
        case .appleTV: return NSLocalizedString("Apple TV", comment: "Device kind")
        case .homePod: return NSLocalizedString("HomePod", comment: "Device kind")
        case .other: return NSLocalizedString("Other", comment: "Device kind")
        }
    }
}
