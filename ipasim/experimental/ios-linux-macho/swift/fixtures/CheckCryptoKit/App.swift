import Foundation
import CryptoKit

private func hex(_ text: String) -> Data {
    let digits = Array(text.utf8)
    return Data(stride(from: 0, to: digits.count, by: 2).map {
        UInt8(String(decoding: digits[$0...($0 + 1)], as: UTF8.self), radix: 16)!
    })
}

@main
struct CheckCryptoKit {
    static func main() throws {
        let abc = Data("abc".utf8)
        let digest = hex("ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad")
        precondition(Data(SHA256.hash(data: abc)) == digest)
        var hash = SHA256()
        hash.update(data: abc.prefix(1))
        var second = hash
        hash.update(data: abc.dropFirst())
        second.update(data: abc)
        precondition(Data(hash.finalize()) == digest && hash.finalize() != second.finalize())
        precondition(Data(Insecure.MD5.hash(data: abc)) == hex("900150983cd24fb0d6963f7d28e17f72"))
        precondition(Data(Insecure.SHA1.hash(data: abc)) == hex("a9993e364706816aba3e25717850c26c9cd0d89d"))

        // RFC 4231 case 1 and RFC 5869 A.1.
        let mac = HMAC<SHA256>.authenticationCode(for: Data("Hi There".utf8), using: SymmetricKey(data: Data(repeating: 11, count: 20)))
        precondition(Data(mac) == hex("b0344c61d8db38535ca8afceaf0bf12b881dc200c9833da726e9376c2e32cff7"))
        let derived = HKDF<SHA256>.deriveKey(inputKeyMaterial: SymmetricKey(data: Data(repeating: 11, count: 22)),
                                            salt: Data(0...12), info: Data(240...249), outputByteCount: 42)
        precondition(derived.withUnsafeBytes { Data($0) } ==
            hex("3cb25f25faacd57a90434f64d0362f2a2d2d0a90cf1a5a4c5db02d56ecc4c5bf34007208d5b887185865"))
        // Nothing given at all, and a long `info`. The first and the last were computed with Python's hmac.
        func bytes(_ key: SymmetricKey) -> Data { key.withUnsafeBytes { Data($0) } }
        let empty = SymmetricKey(data: Data()), input = SymmetricKey(data: Data(repeating: 11, count: 22))
        precondition(bytes(HKDF<SHA256>.deriveKey(inputKeyMaterial: empty, outputByteCount: 32)) ==
            hex("eb70f01dede9afafa449eee1b1286504e1f62388b3f7dd4f956697b0e828fe18"))
        // RFC 5869 A.3.
        precondition(bytes(HKDF<SHA256>.deriveKey(inputKeyMaterial: input, outputByteCount: 42)) ==
            hex("8da4e775a563c18f715f802a063c5a31b8a11f5c5ee1879ec3454e5f3c738d2d9d201395faa4b61a96c8"))
        precondition(bytes(HKDF<SHA256>.deriveKey(inputKeyMaterial: input, info: Data(count: 100_000), outputByteCount: 40)) ==
            hex("e8258bb7bd80c8f95fa9294094cda4e7dd0c5b52f8b052c733c4c5cc617e10c043c69b34c028a0a3"))
        precondition(Data(HMAC<SHA256>.authenticationCode(for: Data(), using: empty)) ==
            hex("b613679a0814d9ec772f95d778c35fc5ff1697c493715653c6c712144292c5ad"))

        // NIST GCM, zero key and one block of zeroes. A changed tag must fail, even for empty plaintext.
        let zeros = Data(count: 16)
        let key = SymmetricKey(data: zeros)
        let nonce = try AES.GCM.Nonce(data: Data(count: 12))
        let box = try AES.GCM.seal(zeros, using: key, nonce: nonce)
        precondition(box.ciphertext == hex("0388dace60b6a392f328c2b971b2fe78"))
        precondition(box.tag == hex("ab6e47d42cec13bdf53a67b21257bddf"))
        let clear = try AES.GCM.open(AES.GCM.SealedBox(combined: box.combined!), using: key)
        precondition(clear == zeros)
        for message in [Data(), zeros] {
            var changed = try AES.GCM.seal(message, using: key).combined!
            changed[changed.count - 1] ^= 1
            do {
                _ = try AES.GCM.open(AES.GCM.SealedBox(combined: changed), using: key)
                fatalError("accepted changed tag")
            } catch CryptoKitError.authenticationFailure {}
        }

        // RFC 8439 section 2.8.2.
        let chacha = SymmetricKey(data: Data(128...159))
        let iv = try ChaChaPoly.Nonce(data: hex("070000004041424344454647"))
        let aad = hex("50515253c0c1c2c3c4c5c6c7")
        let message = Data("Ladies and Gentlemen of the class of '99: If I could offer you only one tip for the future, sunscreen would be it.".utf8)
        let sealed = try ChaChaPoly.seal(message, using: chacha, nonce: iv, authenticating: aad)
        precondition(sealed.tag == hex("1ae10b594f09e26a7e902ecbd0600691"))
        let opened = try ChaChaPoly.open(sealed, using: chacha, authenticating: aad)
        precondition(opened == message)

        // RFC 8032 section 7.1, test 1.
        let sk = try Curve25519.Signing.PrivateKey(rawRepresentation: hex("9d61b19deffd5a60ba844af492ec2cc44449c5697b326919703bac031cae7f60"))
        let signature = try sk.signature(for: Data())
        precondition(sk.publicKey.rawRepresentation == hex("d75a980182b10ab7d54bfed3c964073a0ee172f3daa62325af021a68f707511a"))
        precondition(signature == hex("e5564300c360ac729086e2cc806e828a84877f1eb8e5d974d873e065224901555fb8821590a33bacc61e39701cf9b46bd25bf5f0595bbe24655141438e7a100b"))
        precondition(sk.publicKey.isValidSignature(signature, for: Data()))
        precondition(!sk.publicKey.isValidSignature(signature, for: abc))
        let scalar = Data(count: 31) + Data([1])
        let p = try P256.Signing.PrivateKey(rawRepresentation: scalar)
        precondition(p.x963Representation == hex("046b17d1f2e12c4247f8bce6e563a440f277037d812deb33a0f4a13945d898c2964fe342e2fe1a7f9b8ee7eb4a7c0f9e162bce33576b315ececbb6406837bf51f5") + scalar)
        let signed = try p.signature(for: abc)
        precondition(p.publicKey.isValidSignature(signed, for: abc))
        precondition(!p.publicKey.isValidSignature(signed, for: Data()))
        // RFC 6979 A.2.5, SHA-256 verification.
        let verifier = try P256.Signing.PublicKey(x963Representation: hex(
            "0460fed4ba255a9d31c961eb74c6356d68c049b8923b61fa6ce669622e60f29fb67903fe1008b8bc99a41ae9e95628bc64f2f1b20c2d7e9f5177a3c294d4462299"))
        let reference = try P256.Signing.ECDSASignature(rawRepresentation: hex(
            "efd48b2aacb6a8fd1140dd9cd45e81d69d2c877b56aaf991c34d0ea84eaf3716f7cb1c942d657c41d436c7a1b6e29f65f3e900dbb9aff4064dc4ab2f843acda8"))
        precondition(verifier.isValidSignature(reference, for: Data("sample".utf8)))
        print("CryptoKit vectors passed")
    }
}
