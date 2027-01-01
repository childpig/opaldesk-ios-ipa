import XCTest
@testable import OpalDeskCore

final class AudioConfigTests: XCTestCase {
    func testAudioSpecificConfigParsesAACLC48kHzStereo() {
        // AudioSpecificConfig: objectType=2 (AAC-LC), freqIndex=3 (48000), channelConfig=2 (stereo)
        let asc = Data([0x11, 0x90])
        let info = AudioSpecificConfigInfo.parse(asc)
        XCTAssertEqual(info?.audioObjectType, 2)
        XCTAssertEqual(info?.sampleRate, 48000)
        XCTAssertEqual(info?.channels, 2)
        XCTAssertNil(AudioSpecificConfigInfo.parse(Data([0x11])))
    }

    func testESDSWrapping() {
        let esds = AudioSpecificConfigInfo.wrapInESDS(Data([0x11, 0x90]))
        XCTAssertEqual(Array(esds.prefix(4)), [0x03, 0x19, 0x00, 0x00])
        XCTAssertEqual(esds.suffix(7), Data([0x06, 0x01, 0x02, 0x05, 0x02, 0x11, 0x90]))
        XCTAssertTrue(AudioSpecificConfigInfo.wrapInESDS(Data()).isEmpty)
    }

    func testAudioConfigPayloadDecode() throws {
        var bytes: [UInt8] = [OpalCastAudioCodec.aacLC.rawValue]
        bytes.append(contentsOf: [0x00, 0x00, 0xBB, 0x80]) // 48000
        bytes.append(2)                                     // stereo
        bytes.append(contentsOf: [0x11, 0x90])              // ASC

        let config = try AudioConfigPayload.decode(from: Data(bytes))
        XCTAssertEqual(config.codec, .aacLC)
        XCTAssertEqual(config.sampleRate, 48000)
        XCTAssertEqual(config.channels, 2)
        XCTAssertEqual(config.codecSpecificData, Data([0x11, 0x90]))

        let pipeline = AudioStreamPlayer.makeConverter(for: config)
        XCTAssertNotNil(pipeline)
        XCTAssertEqual(pipeline?.outputFormat.sampleRate, 48000)
        XCTAssertEqual(pipeline?.outputFormat.channelCount, 2)
    }

    func testPCM16ConfigConverter() {
        let config = AudioConfigPayload(
            codec: .pcm16,
            sampleRate: 48000,
            channels: 2,
            codecSpecificData: Data()
        )
        let pipeline = AudioStreamPlayer.makeConverter(for: config)
        XCTAssertNotNil(pipeline)
        XCTAssertEqual(pipeline?.inputFormat.commonFormat, .pcmFormatInt16)
    }
}
