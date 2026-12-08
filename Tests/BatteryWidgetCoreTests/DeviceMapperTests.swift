import XCTest
@testable import BatteryWidgetCore

final class DeviceMapperTests: XCTestCase {
    func testMapsBatteryKindChargingAndLocation() throws {
        let json = """
        {
          "id": "device-1",
          "name": "Lucas's iPhone",
          "deviceDisplayName": "iPhone",
          "deviceModel": "iPhone 15 Pro",
          "rawDeviceModel": "iPhone16,1",
          "deviceClass": "iPhone",
          "batteryLevel": 0.72,
          "batteryStatus": "Charging",
          "location": {
            "latitude": -23.5505,
            "longitude": -46.6333,
            "timeStamp": 1700000000000,
            "horizontalAccuracy": 12,
            "isOld": false
          },
          "locationEnabled": true,
          "thisDevice": false
        }
        """.data(using: .utf8)!

        let device = try JSONDecoder().decode(FindMyDevice.self, from: json)
        let mapped = DeviceMapper.map(
            device,
            now: Date(timeIntervalSince1970: 1_700_000_000)
        )

        XCTAssertEqual(mapped.id, "device-1")
        XCTAssertEqual(mapped.name, "Lucas's iPhone")
        XCTAssertEqual(mapped.kind, .iphone)
        XCTAssertEqual(mapped.battery, 72)
        XCTAssertEqual(mapped.isCharging, true)
        XCTAssertEqual(mapped.location?.latitude ?? 0, -23.5505, accuracy: 0.0001)
        XCTAssertEqual(mapped.location?.longitude ?? 0, -46.6333, accuracy: 0.0001)
        XCTAssertEqual(
            mapped.location?.timestamp.timeIntervalSince1970 ?? 0,
            1_700_000_000,
            accuracy: 0.001
        )
        XCTAssertEqual(mapped.location?.horizontalAccuracy, 12)
    }

    func testUnknownBatteryAndZeroLocationBecomeNil() throws {
        let json = """
        {
          "id": "device-2",
          "name": "Apple Watch",
          "deviceClass": "Watch",
          "batteryLevel": -1,
          "batteryStatus": "Unknown",
          "location": {
            "latitude": 0,
            "longitude": 0,
            "timeStamp": 1700000000000
          },
          "locationEnabled": false,
          "thisDevice": false
        }
        """.data(using: .utf8)!

        let device = try JSONDecoder().decode(FindMyDevice.self, from: json)
        let mapped = DeviceMapper.map(device)

        XCTAssertNil(mapped.battery)
        XCTAssertEqual(mapped.kind, .watch)
        XCTAssertNil(mapped.location)
        XCTAssertEqual(mapped.isCharging, false)
    }

    func testBatteryPercentAcceptsFractionsAndPercentages() {
        XCTAssertEqual(DeviceMapper.batteryPercent(from: 0.72), 72)
        XCTAssertEqual(DeviceMapper.batteryPercent(from: 1.0), 100)
        XCTAssertEqual(DeviceMapper.batteryPercent(from: 87), 87)
        XCTAssertNil(DeviceMapper.batteryPercent(from: -1))
        XCTAssertNil(DeviceMapper.batteryPercent(from: 101))
        XCTAssertNil(DeviceMapper.batteryPercent(from: nil))
    }

    func testKinds() throws {
        let cases: [(String, String, DeviceKind)] = [
            ("iPhone", "iPhone 15", .iphone),
            ("iPad", "iPad Pro", .ipad),
            ("Watch", "Apple Watch", .watch),
            ("Mac", "MacBook Pro", .mac),
            ("AirPods", "AirPods Pro", .airpods),
            ("Audio", "Beats Studio", .airpods),
            ("Mouse", "Magic Mouse", .mouse),
            ("Keyboard", "Magic Keyboard", .keyboard),
            ("Trackpad", "Magic Trackpad", .trackpad),
            ("Apple TV", "Living Room", .appleTV),
            ("HomePod", "Kitchen", .homePod)
        ]

        for (deviceClass, name, expected) in cases {
            let json = """
            {"id":"x","name":"\(name)","deviceClass":"\(deviceClass)"}
            """.data(using: .utf8)!
            let device = try JSONDecoder().decode(FindMyDevice.self, from: json)
            XCTAssertEqual(DeviceMapper.kind(for: device), expected, "\(deviceClass) \(name)")
        }
    }

    func testCookieHeader() {
        let session = Session(cookies: [
            CookieData(name: "X-APPLE-WEBAUTH-USER", value: "123", domain: ".icloud.com", path: "/"),
            CookieData(name: "X-APPLE-WEBAUTH-TOKEN", value: "abc", domain: ".icloud.com", path: "/")
        ])
        XCTAssertEqual(
            session.cookieHeader,
            "X-APPLE-WEBAUTH-USER=123; X-APPLE-WEBAUTH-TOKEN=abc"
        )
    }
}
