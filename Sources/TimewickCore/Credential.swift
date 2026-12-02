import Foundation
import CryptoKit

public enum OTPKind: String, Codable { case totp, hotp }
public enum OTPAlgorithm: String, Codable { case sha1, sha256, sha512 }

public struct Credential: Identifiable, Codable, Equatable {
    public var id = UUID()
    public var issuer: String
    public var account: String
    public let secret: Data
    public let kind: OTPKind
    public let algorithm: OTPAlgorithm
    public let digits: Int
    public let period: Int
    public var counter: UInt64

    public init(issuer: String, account: String, secret: Data, kind: OTPKind = .totp,
                algorithm: OTPAlgorithm = .sha1, digits: Int = 6, period: Int = 30, counter: UInt64 = 0) {
        self.issuer = issuer
        self.account = account
        self.secret = secret
        self.kind = kind
        self.algorithm = algorithm
        self.digits = digits
        self.period = period
        self.counter = counter
    }

    public var title: String { issuer.isEmpty ? account : issuer }

    // A refreshed HOTP counter and a new local UUID do not make a new account.
    public func matches(_ other: Self) -> Bool {
        issuer == other.issuer && account == other.account && secret == other.secret &&
        kind == other.kind && algorithm == other.algorithm && digits == other.digits &&
        (kind == .hotp || period == other.period)
    }

    public var isValid: Bool {
        !secret.isEmpty && (!issuer.isEmpty || !account.isEmpty) &&
        (6...8).contains(digits) && period > 0
    }

    public func code(at date: Date) -> String {
        guard isValid else { return "" }
        let seconds = max(0, date.timeIntervalSince1970)
        let movingFactor = kind == .hotp ? counter : UInt64(floor(seconds / Double(period)))
        var bigEndian = movingFactor.bigEndian
        let message = withUnsafeBytes(of: &bigEndian) { Data($0) }
        let key = SymmetricKey(data: secret)
        let bytes: [UInt8]
        switch algorithm {
        case .sha1: bytes = Array(HMAC<Insecure.SHA1>.authenticationCode(for: message, using: key))
        case .sha256: bytes = Array(HMAC<SHA256>.authenticationCode(for: message, using: key))
        case .sha512: bytes = Array(HMAC<SHA512>.authenticationCode(for: message, using: key))
        }
        let offset = Int(bytes[bytes.count - 1] & 15)
        let binary = bytes[offset..<(offset + 4)].reduce(UInt32(0)) { ($0 << 8) | UInt32($1) } & 0x7fff_ffff
        let divisor: UInt32 = [1_000_000, 10_000_000, 100_000_000][digits - 6]
        let value = binary % divisor
        return String(format: "%0*u", digits, value)
    }

    public func fractionRemaining(at date: Date) -> Double {
        guard period > 0 else { return 0 }
        return 1 - max(0, date.timeIntervalSince1970).truncatingRemainder(dividingBy: Double(period)) / Double(period)
    }
}

public extension Credential {
    /// A one-off code for a setup key typed or pasted by hand: the usual six digits, SHA-1, 30 seconds.
    /// The key goes through the same Base32 check and size limits as a key from a QR code; spaces,
    /// dashes, line breaks and lower case are accepted. Nothing is saved.
    static func quickCode(setupKey text: String) -> Credential? {
        let compact = String(String.UnicodeScalarView(text.unicodeScalars.filter { !CharacterSet.whitespacesAndNewlines.contains($0) }))
        guard let secret = try? Base32.decode(compact) else { return nil }
        return Credential(issuer: "Quick Code", account: "", secret: secret)
    }
}
