import XCTest
@testable import OpalDeskCore

final class OpalCastWireTests: XCTestCase {
    func testFrameHeaderAndRoundTrip() throws {
        let frame = OpalCastFrame(
            type: .inputMouse,
            flags: 0,
            timestampUs: 1_234_567,
            payload: InputMousePayload(
                action: .moveAbs,
                x: 100.5,
                y: 200.25,
                buttons: []
            ).encode()
        )
        let data = try frame.encode()
        XCTAssertEqual(Array(data.prefix(4)), OpalCastProtocol.magicBytes)
        XCTAssertEqual(data.count, OpalCastProtocol.headerSize + frame.payload.count)

        var decoder = OpalCastStreamDecoder()
        decoder.append(data.prefix(7))
        XCTAssertNil(try decoder.decodeNextFrame())
        decoder.append(data.dropFirst(7))
        let decoded = try decoder.decodeNextFrame()
        XCTAssertEqual(decoded?.type, .inputMouse)
        XCTAssertEqual(decoded?.timestampUs, 1_234_567)
        XCTAssertEqual(decoded?.payload, frame.payload)
    }

    func testHelloEncodesIOSPlatform() throws {
        let hello = HelloPayload(
            clientName: "iPhone",
            clientId: "ios-test-id",
            preferredCodec: OpalCastVideoCodec.hevc.preferredName,
            clientPlatform: "ios",
            sessionRole: OpalCastSessionRole.desktop.rawValue,
            transportHint: OpalCastTransportHint.wifiTls.rawValue
        )
        let data = try hello.encode()
        let obj = try XCTUnwrap(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        XCTAssertEqual(obj["clientPlatform"] as? String, "ios")
        XCTAssertEqual(obj["protocolVersion"] as? Int, 2)
        XCTAssertEqual(obj["sessionRole"] as? String, "desktop")
    }

    func testTouchPayloadEncodesPointers() throws {
        let payload = InputTouchPayload(
            action: .down,
            actionIndex: 0,
            pointers: [TouchPointer(pointerId: 1, x: 640, y: 360, pressure: 1.0)]
        )
        XCTAssertEqual(payload.encode().count, 3 + 16)
    }

    func testFingerprintNormalization() {
        let raw = "AABB:CCDD-1122:3344"
        XCTAssertEqual(FingerprintUtil.normalize(raw), "aabbccdd11223344")
        XCTAssertEqual(FingerprintUtil.formatShort(raw), "AABB-CCDD-1122-3344")
    }
}
