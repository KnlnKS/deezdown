import CommonCrypto
import CryptoKit
import Foundation

enum StripeCrypto {
    static let blockSize = 2048
    static let groupSize = 6144

    static let secret = Array("g4el58wc0zvf9na1".utf8)
    static let iv: [UInt8] = [0, 1, 2, 3, 4, 5, 6, 7]
    static let hexDigits = Array("0123456789abcdef".utf8)

    static func blowfishKey(trackID: String) -> [UInt8] {
        let digest = Insecure.MD5.hash(data: Data(trackID.utf8))
        let hex = digest.flatMap { [hexDigits[Int($0 >> 4)], hexDigits[Int($0 & 0x0F)]] }
        return (0..<16).map { hex[$0] ^ hex[$0 + 16] ^ secret[$0] }
    }
}

struct StripeDecryptError: Error {}

/// Deciphers a stream as it arrives: the first 2048 bytes of every 6144 are Blowfish CBC, and
/// each group is deciphered in place in one buffer and handed on from there.
final class StripeDecryptor {
    private let cryptor: CCCryptorRef
    /// Bytes short of a whole group, waiting for the next chunk.
    private var pending: [UInt8] = []
    private var sawFirstBytes = false
    /// The zeros dropped from the front of the stream.
    private(set) var skipped = 0

    init(trackID: String) throws {
        let key = StripeCrypto.blowfishKey(trackID: trackID)
        var ref: CCCryptorRef?
        let status = key.withUnsafeBytes { keyBuf in
            StripeCrypto.iv.withUnsafeBytes { ivBuf in
                CCCryptorCreateWithMode(
                    CCOperation(kCCDecrypt),
                    CCMode(kCCModeCBC),
                    CCAlgorithm(kCCAlgorithmBlowfish),
                    CCPadding(ccNoPadding),
                    ivBuf.baseAddress,
                    keyBuf.baseAddress,
                    key.count,
                    nil, 0, 0,
                    CCModeOptions(0),
                    &ref
                )
            }
        }
        guard status == kCCSuccess, let ref else { throw StripeDecryptError() }
        cryptor = ref
        pending.reserveCapacity(1 << 17)
    }

    deinit {
        CCCryptorRelease(cryptor)
    }

    func consume(_ chunk: some Collection<UInt8>, into emit: (UnsafeRawBufferPointer) throws -> Void) throws {
        pending.append(contentsOf: chunk)
        let whole = pending.count - pending.count % StripeCrypto.groupSize
        guard whole > 0 else { return }
        try pending.withUnsafeMutableBytes { buffer in
            for offset in stride(from: 0, to: whole, by: StripeCrypto.groupSize) {
                try decryptBlock(at: buffer.baseAddress! + offset)
            }
            try emitDepadded(UnsafeRawBufferPointer(rebasing: buffer[..<whole]), emit)
        }
        pending.removeFirst(whole)
    }

    func finish(into emit: (UnsafeRawBufferPointer) throws -> Void) throws {
        try pending.withUnsafeMutableBytes { buffer in
            if buffer.count >= StripeCrypto.blockSize { try decryptBlock(at: buffer.baseAddress!) }
            try emitDepadded(UnsafeRawBufferPointer(buffer), emit)
        }
        pending.removeAll()
    }

    private func decryptBlock(at block: UnsafeMutableRawPointer) throws {
        var status = StripeCrypto.iv.withUnsafeBytes { CCCryptorReset(cryptor, $0.baseAddress) }
        guard status == kCCSuccess else { throw StripeDecryptError() }
        var moved = 0
        status = CCCryptorUpdate(cryptor, block, StripeCrypto.blockSize, block, StripeCrypto.blockSize, &moved)
        guard status == kCCSuccess, moved == StripeCrypto.blockSize else { throw StripeDecryptError() }
    }

    /// Some streams open with zeros ahead of the audio; an MP4's length field is the exception.
    private func emitDepadded(_ bytes: UnsafeRawBufferPointer, _ emit: (UnsafeRawBufferPointer) throws -> Void) throws {
        guard !sawFirstBytes, !bytes.isEmpty else { return try emit(bytes) }
        sawFirstBytes = true
        if bytes[0] != 0 || (bytes.count >= 8 && bytes[4..<8].elementsEqual("ftyp".utf8)) { return try emit(bytes) }
        skipped = bytes.firstIndex { $0 != 0 } ?? bytes.count
        guard skipped < bytes.count else { return }
        try emit(UnsafeRawBufferPointer(rebasing: bytes[skipped...]))
    }
}
