import Foundation

public enum DeviceMapper {
    public static func map(_ device: FindMyDevice, now: Date = .now) -> AppleDevice {
        let name = device.name?.trimmingCharacters(in: .whitespacesAndNewlines)
        let displayName = (name?.isEmpty == false ? name : nil)
            ?? device.deviceDisplayName
            ?? device.deviceModel
            ?? "Apple Device"

        return AppleDevice(
            id: device.id,
            name: displayName,
            model: device.deviceModel ?? device.rawDeviceModel ?? "",
            kind: kind(for: device),
            battery: batteryPercent(from: device.batteryLevel),
            isCharging: isCharging(device.batteryStatus),
            location: location(from: device.location, now: now),
            locationEnabled: device.locationEnabled ?? false,
            isCurrentDevice: device.thisDevice ?? false,
            lastFetched: now
        )
    }

    /// Find My reports 0...1. Some older payloads used 0...100, so accept both.
    public static func batteryPercent(from raw: Double?) -> Int? {
        guard let raw, raw.isFinite, raw >= 0 else { return nil }
        let value = raw <= 1.0 ? raw * 100 : raw
        guard value <= 100 else { return nil }
        return Int(value.rounded())
    }

    public static func isCharging(_ status: String?) -> Bool? {
        guard let status else { return nil }
        return status.caseInsensitiveCompare("Charging") == .orderedSame
    }

    public static func kind(for device: FindMyDevice) -> DeviceKind {
        let haystack = [
            device.deviceClass,
            device.rawDeviceModel,
            device.deviceModel,
            device.name,
            device.deviceDisplayName
        ]
        .compactMap { $0 }
        .joined(separator: " ")
        .lowercased()

        if haystack.contains("airpods") || haystack.contains("beats") {
            return .airpods
        }
        if haystack.contains("iphone") {
            return .iphone
        }
        if haystack.contains("ipad") {
            return .ipad
        }
        if haystack.contains("watch") {
            return .watch
        }
        if haystack.contains("macbook") || haystack.contains("imac")
            || haystack.contains("mac mini") || haystack.contains("mac studio")
            || haystack.contains("mac pro") || haystack.contains("mac") {
            return .mac
        }
        if haystack.contains("apple tv") || haystack.contains("appletv") {
            return .appleTV
        }
        if haystack.contains("homepod") {
            return .homePod
        }
        if haystack.contains("mouse") {
            return .mouse
        }
        if haystack.contains("keyboard") {
            return .keyboard
        }
        if haystack.contains("trackpad") {
            return .trackpad
        }
        if haystack.contains("headphone") || haystack.contains("audio") {
            return .headphones
        }
        return .other
    }

    public static func location(from location: FindMyLocation?, now: Date) -> DeviceLocation? {
        guard let location,
              let latitude = location.latitude,
              let longitude = location.longitude,
              latitude.isFinite,
              longitude.isFinite
        else {
            return nil
        }

        // Find My uses 0,0 when it has no position.
        guard abs(latitude) > 0.0001 || abs(longitude) > 0.0001 else {
            return nil
        }

        let timestamp: Date
        if let timeStamp = location.timeStamp, timeStamp > 0 {
            timestamp = Date(timeIntervalSince1970: timeStamp / 1000)
        } else {
            timestamp = now
        }

        return DeviceLocation(
            latitude: latitude,
            longitude: longitude,
            timestamp: timestamp,
            horizontalAccuracy: location.horizontalAccuracy,
            isOld: location.isOld ?? false
        )
    }
}
