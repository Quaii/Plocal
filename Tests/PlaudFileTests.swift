import AVFoundation
import Foundation
import Security
import Testing
@testable import LocalPlaud

final class Fixtures {
    static let ogg = try! Data(contentsOf: Bundle(for: Fixtures.self).url(forResource: "speech", withExtension: "ogg")!)
}

/// A recording file put together the way the recorder does it, with a key made for the test.
struct PlaudFileTests {
    let privateKey: SecKey
    let file: Data

    init() throws {
        privateKey = try #require(SecKeyCreateRandomKey([kSecAttrKeyType: kSecAttrKeyTypeRSA, kSecAttrKeySizeInBits: 2048] as CFDictionary, nil))
        let contentKey = Data((0..<32).map { UInt8($0 * 7 & 255) }), nonce = Data((0..<12).map { UInt8($0 + 40) }), counter: UInt32 = 5
        let wrapped = try #require(SecKeyCreateEncryptedData(SecKeyCopyPublicKey(privateKey)!, .rsaEncryptionPKCS1, contentKey as CFData, nil)) as Data
        var header = Data(count: 512)
        header.replaceSubrange(0..<8, with: Data("PLAUD.AI".utf8))
        header[8] = 1
        header[11] = 2 // 512, little endian
        header.replaceSubrange(128..<132, with: withUnsafeBytes(of: counter.littleEndian) { Data($0) })
        header.replaceSubrange(132..<144, with: nonce)
        header.replaceSubrange(256..<512, with: wrapped)
        file = header + Crypto.chacha20(Fixtures.ogg, key: contentKey, nonce: nonce, counter: counter)
    }

    @Test func decryptsToTheSameSound() throws {
        let clear = try Crypto.decryptRecordingFile(file, privateKey: privateKey)
        #expect(clear == Fixtures.ogg)
        #expect(Crypto.isCompleteOgg(clear))
    }

    @Test func noticesDamageAndMissingEnds() throws {
        var damaged = file
        damaged[file.count / 2] ^= 1
        #expect(!Crypto.isCompleteOgg(try Crypto.decryptRecordingFile(damaged, privateKey: privateKey)))
        #expect(!Crypto.isCompleteOgg(try Crypto.decryptRecordingFile(file.prefix(file.count * 2 / 3), privateKey: privateKey)))
    }

    /// The published test vector of RFC 8439, section 2.4.2.
    @Test func cipherMatchesTheStandard() {
        let text = Data("Ladies and Gentlemen of the class of '99: If I could offer you only one tip for the future, sunscreen would be it.".utf8)
        let out = Crypto.chacha20(text, key: Data(0..<32), nonce: Data([0, 0, 0, 0, 0, 0, 0, 0x4a, 0, 0, 0, 0]), counter: 1)
        #expect(out.prefix(8) == Data([0x6e, 0x2e, 0x35, 0x9a, 0x25, 0x68, 0xf9, 0x80]))
    }

    /// The recorder's sound format has to play, report its length and open for transcription without being converted.
    @Test func soundPlaysOnThisSystem() async throws {
        let url = URL.temporaryDirectory.appending(path: "\(UUID().uuidString).ogg")
        try Fixtures.ogg.write(to: url)
        defer { try? FileManager.default.removeItem(at: url) }
        let player = try AVAudioPlayer(contentsOf: url)
        #expect(abs(player.duration - 14.9) < 0.3)
        player.currentTime = 7
        #expect(abs(player.currentTime - 7) < 0.3)
        let seconds = try #require(await AudioFiles.duration(of: url))
        #expect(abs(seconds - 14.9) < 0.3)
        let read = try AVAudioFile(forReading: url)
        let buffer = try #require(AVAudioPCMBuffer(pcmFormat: read.processingFormat, frameCapacity: 48_000))
        try read.read(into: buffer)
        #expect(buffer.frameLength > 0)
    }

    @Test @MainActor func findsTheSerialNumberInAdvertisements() {
        let serial: [UInt8] = [0x88, 0x10, 0x12, 0x34, 0x56, 0x78, 0x90, 0x12]
        #expect(BLEManager.serial(fromManufacturerData: Data([0x4c, 0x50, 1, 9, 2, 1, 0, 8] + serial)) == "8810123456789012")
        #expect(BLEManager.serial(fromManufacturerData: Data([0x4c, 0x00, 2, 21, 1, 2, 3])) == nil)
    }
}
