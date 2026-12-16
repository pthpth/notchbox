import CoreAudio
import Foundation
import XCTest
@testable import NotchBoxCore

final class SoundControlsTests: XCTestCase {

    func testVolumeAndBalanceClamping() {
        // Volume clamping
        XCTAssertEqual(SoundControlsStore.clampVolume(-0.25), 0.0, accuracy: 0.0001)
        XCTAssertEqual(SoundControlsStore.clampVolume(0.0), 0.0, accuracy: 0.0001)
        XCTAssertEqual(SoundControlsStore.clampVolume(0.42), 0.42, accuracy: 0.0001)
        XCTAssertEqual(SoundControlsStore.clampVolume(1.5), 1.0, accuracy: 0.0001)
        XCTAssertEqual(SoundControlsStore.clampVolume(.nan), 0.0, accuracy: 0.0001)
        XCTAssertEqual(SoundControlsStore.clampVolume(.infinity), 0.0, accuracy: 0.0001)

        // Balance clamping
        XCTAssertEqual(SoundControlsStore.clampBalance(-1.0), 0.0, accuracy: 0.0001)
        XCTAssertEqual(SoundControlsStore.clampBalance(0.25), 0.25, accuracy: 0.0001)
        XCTAssertEqual(SoundControlsStore.clampBalance(0.5), 0.5, accuracy: 0.0001)
        XCTAssertEqual(SoundControlsStore.clampBalance(2.0), 1.0, accuracy: 0.0001)
        XCTAssertEqual(SoundControlsStore.clampBalance(.nan), 0.5, accuracy: 0.0001)
    }

    func testBalanceLabelFormatting() {
        XCTAssertEqual(SoundControlsStore.balanceLabel(for: 0.0), "L 100")
        XCTAssertEqual(SoundControlsStore.balanceLabel(for: 0.25), "L 50")
        XCTAssertEqual(SoundControlsStore.balanceLabel(for: 0.5), "Center")
        XCTAssertEqual(SoundControlsStore.balanceLabel(for: 0.505), "Center")
        XCTAssertEqual(SoundControlsStore.balanceLabel(for: 0.75), "R 50")
        XCTAssertEqual(SoundControlsStore.balanceLabel(for: 1.0), "R 100")
        XCTAssertEqual(SoundControlsStore.balanceLabel(for: -0.5), "L 100")
        XCTAssertEqual(SoundControlsStore.balanceLabel(for: 1.5), "R 100")
    }

    func testSoundProfileCodableRoundTripAndDefaults() throws {
        // Default profiles exist and have expected names
        let defaults = SoundControlsStore.defaultProfiles
        XCTAssertEqual(defaults.map(\.name), ["Focus", "Meeting", "Quiet"])
        XCTAssertTrue(defaults.allSatisfy(\.isBuiltIn))

        // Full round-trip
        let custom = SoundProfile(
            name: "Studio",
            volume: 0.85,
            outputDeviceName: "MacBook Pro Speakers",
            inputDeviceName: "Shure MV7",
            micMuted: false,
            isBuiltIn: false
        )
        let original = defaults + [custom]
        let data = try SoundControlsStore.encodeProfiles(original)
        let decoded = try SoundControlsStore.decodeProfiles(from: data)
        XCTAssertEqual(decoded, original)

        // Minimal JSON without isBuiltIn decodes cleanly and clamps out-of-range volume
        let minimalJSON = """
        [
          {
            "id": "11111111-2222-3333-4444-555555555555",
            "name": "Late Night",
            "volume": 1.4,
            "outputDeviceName": "AirPods Pro",
            "micMuted": true
          }
        ]
        """.data(using: .utf8)!
        let parsed = try SoundControlsStore.decodeProfiles(from: minimalJSON)
        XCTAssertEqual(parsed.count, 1)
        XCTAssertEqual(parsed[0].name, "Late Night")
        XCTAssertEqual(parsed[0].volume, 1.0, accuracy: 0.0001)
        XCTAssertEqual(parsed[0].outputDeviceName, "AirPods Pro")
        XCTAssertNil(parsed[0].inputDeviceName)
        XCTAssertTrue(parsed[0].micMuted)
        XCTAssertFalse(parsed[0].isBuiltIn)
    }

    func testMatchingDeviceIDByName() {
        let devices: [AudioEndpointDevice] = [
            AudioEndpointDevice(id: 101, name: "MacBook Pro Speakers", isInput: false, isOutput: true),
            AudioEndpointDevice(id: 102, name: "AirPods Pro", isInput: true, isOutput: true),
            AudioEndpointDevice(id: 103, name: "External Studio DAC", isInput: false, isOutput: true)
        ]

        // Exact match
        XCTAssertEqual(SoundControlsStore.matchingDeviceID(named: "AirPods Pro", in: devices), 102)
        // Case-insensitive match & whitespace trimming
        XCTAssertEqual(SoundControlsStore.matchingDeviceID(named: "  airpods pro  ", in: devices), 102)
        XCTAssertEqual(SoundControlsStore.matchingDeviceID(named: "MACBOOK PRO SPEAKERS", in: devices), 101)
        // Missing / empty / nil
        XCTAssertNil(SoundControlsStore.matchingDeviceID(named: "Unknown Headset", in: devices))
        XCTAssertNil(SoundControlsStore.matchingDeviceID(named: "   ", in: devices))
        XCTAssertNil(SoundControlsStore.matchingDeviceID(named: nil, in: devices))
    }

    func testStepSizeNormalizationAndQuickSteps() {
        XCTAssertEqual(SoundControlsStore.normalizeStepSize(5), 5)
        XCTAssertEqual(SoundControlsStore.normalizeStepSize(10), 10)
        XCTAssertEqual(SoundControlsStore.normalizeStepSize(3), 5)
        XCTAssertEqual(SoundControlsStore.normalizeStepSize(15), 10)
        XCTAssertEqual(SoundControlsStore.quickVolumeSteps.count, 5)
        XCTAssertEqual(SoundControlsStore.quickVolumeSteps.first?.value, 0.0)
        XCTAssertEqual(SoundControlsStore.quickVolumeSteps.last?.value, 1.0)
    }
}
