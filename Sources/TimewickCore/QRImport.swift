import Foundation

/// Reads the text of a scanned QR code: a single `otpauth://totp|hotp/...` URI, or one part of a
/// Google Authenticator export (`otpauth-migration://offline?data=...`).
///
/// Export parts may arrive in any order. `ingest` returns `nil` while parts are missing and the full list
/// of accounts once every part has been read, then starts empty again. A failed scan leaves earlier
/// progress untouched; a part from another export, or a part that contradicts one already read, is refused
/// until `startOver()` is called. Everything runs offline and errors never echo the scanned text.
public struct QRImport {
    /// Largest QR text accepted. A version 40 QR holds at most 4,296 alphanumeric characters.
    public static let maxPayloadLength = 4_400
    /// Largest decoded export part, in bytes. A version 40 QR holds at most 2,953 bytes.
    public static let maxExportBytes = 4_096
    /// Most parts one export may announce, and most accounts it may carry in total.
    public static let maxParts = 64
    public static let maxAccounts = 1_000
    /// Longest accepted secret, in bytes (SHA-512 block size is 128).
    public static let maxSecretBytes = 128
    /// Longest accepted issuer or account name, in UTF-8 bytes.
    public static let maxNameBytes = 512

    private struct Batch {
        let id: Int64
        let size: Int
        var parts: [Int: (bytes: Data, credentials: [Credential])] = [:]
    }

    private var batch: Batch?

    public init() {}

    /// Export parts read so far; 0 when no export is in progress.
    public var received: Int { batch?.parts.count ?? 0 }
    /// Parts the export in progress consists of; 0 when no export is in progress.
    public var total: Int { batch?.size ?? 0 }

    /// Drops a partly read export.
    public mutating func startOver() {
        batch = nil
    }

    /// Accepts the text of one QR code. Returns the accounts when they are complete, `nil` while
    /// export parts are still missing.
    public mutating func ingest(_ payload: String) throws -> [Credential]? {
        let text = payload.trimmingCharacters(in: .whitespacesAndNewlines)
        guard text.utf8.count <= Self.maxPayloadLength else { throw QRImportError.tooLarge }
        let lower = text.lowercased()
        if lower.hasPrefix("otpauth-migration://") {
            return try ingestExport(text)
        }
        if lower.hasPrefix("otpauth://") {
            guard batch == nil else { throw QRImportError.exportInProgress }
            return [try OTPAuthURI.parse(text)]
        }
        throw QRImportError.notAnAuthenticatorCode
    }

    // MARK: Google Authenticator export

    private mutating func ingestExport(_ text: String) throws -> [Credential]? {
        let bytes = try MigrationURI.data(from: text)
        let part = try MigrationPayload.decode(bytes)

        guard !part.credentials.isEmpty else { throw QRImportError.emptyExport }
        let size = max(part.batchSize, 1)
        guard size <= Self.maxParts, part.batchIndex >= 0, part.batchIndex < size else {
            throw QRImportError.malformedExport
        }

        if var current = batch {
            guard current.id == part.batchID, current.size == size else { throw QRImportError.differentExport }
            if let known = current.parts[part.batchIndex] {
                // The same QR read twice changes nothing; a different one in the same place is a conflict.
                guard known.bytes == bytes else { throw QRImportError.conflictingPart }
                return nil
            }
            let count = current.parts.values.reduce(part.credentials.count) { $0 + $1.credentials.count }
            guard count <= Self.maxAccounts else { throw QRImportError.tooManyAccounts }
            current.parts[part.batchIndex] = (bytes, part.credentials)
            batch = current
        } else {
            var fresh = Batch(id: part.batchID, size: size)
            fresh.parts[part.batchIndex] = (bytes, part.credentials)
            batch = fresh
        }

        guard let done = batch, done.parts.count == done.size else { return nil }
        batch = nil
        let credentials = (0..<done.size).flatMap { done.parts[$0]!.credentials }
        guard !credentials.isEmpty else { throw QRImportError.emptyExport }
        return credentials
    }
}

// MARK: - Errors

public enum QRImportError: Error, Equatable, LocalizedError {
    case tooLarge
    case notAnAuthenticatorCode
    case malformedCode
    case unsupportedType
    case missingSecret
    case invalidSecret
    case unsupportedAlgorithm
    case invalidDigits
    case invalidPeriod
    case invalidCounter
    case duplicateParameter
    case malformedExport
    case emptyExport
    case tooManyAccounts
    case differentExport
    case conflictingPart
    case exportInProgress

    public var errorDescription: String? {
        switch self {
        case .tooLarge: return "This QR code holds more data than a sign-in code can."
        case .notAnAuthenticatorCode: return "This QR code isn't a two-factor sign-in code."
        case .malformedCode: return "This sign-in code is damaged or incomplete."
        case .unsupportedType: return "This kind of sign-in code isn't supported."
        case .missingSecret: return "This sign-in code has no secret key."
        case .invalidSecret: return "The secret key in this code isn't valid."
        case .unsupportedAlgorithm: return "This code uses a hash algorithm Timewick 2FA doesn't support."
        case .invalidDigits: return "This code asks for an unsupported number of digits."
        case .invalidPeriod: return "This code has an invalid refresh interval."
        case .invalidCounter: return "This counter-based code has an invalid counter."
        case .duplicateParameter: return "This sign-in code repeats a setting, so it can't be trusted."
        case .malformedExport: return "This Google Authenticator export code is damaged or incomplete."
        case .emptyExport: return "This Google Authenticator export contains no accounts."
        case .tooManyAccounts: return "This export contains too many accounts."
        case .differentExport: return "This QR code belongs to a different export. Start over to scan it."
        case .conflictingPart: return "This QR code doesn't match the part already scanned. Start over to scan again."
        case .exportInProgress: return "Finish scanning the export, or start over, before adding another code."
        }
    }
}

// MARK: - otpauth://

enum OTPAuthURI {
    static func parse(_ text: String) throws -> Credential {
        // otpauth://TYPE/LABEL?QUERY — parsed by hand so unusual but valid labels are not rejected.
        let afterScheme = text.dropFirst("otpauth://".count)
        guard let slash = afterScheme.firstIndex(of: "/") else { throw QRImportError.malformedCode }
        let type = afterScheme[..<slash].lowercased()
        let rest = afterScheme[afterScheme.index(after: slash)...]
        let labelPart: Substring
        let queryPart: Substring
        if let question = rest.firstIndex(of: "?") {
            labelPart = rest[..<question]
            queryPart = rest[rest.index(after: question)...]
        } else {
            labelPart = rest
            queryPart = ""
        }

        let kind: OTPKind
        switch type {
        case "totp": kind = .totp
        case "hotp": kind = .hotp
        default: throw QRImportError.unsupportedType
        }

        var query: [String: String] = [:]
        for pair in queryPart.split(separator: "&", omittingEmptySubsequences: true) {
            let pieces = pair.split(separator: "=", maxSplits: 1, omittingEmptySubsequences: false)
            guard let rawKey = pieces.first, let key = decodePercent(rawKey)?.lowercased() else {
                throw QRImportError.malformedCode
            }
            guard let value = decodePercent(pieces.count > 1 ? pieces[1] : "") else { throw QRImportError.malformedCode }
            guard query[key] == nil else { throw QRImportError.duplicateParameter }
            query[key] = value
        }

        guard let secretText = query["secret"], !secretText.isEmpty else { throw QRImportError.missingSecret }
        let secret = try Base32.decode(secretText)

        guard let label = decodePercent(labelPart) else { throw QRImportError.malformedCode }
        let (labelIssuer, account) = splitLabel(label)
        let paramIssuer = query["issuer"].map(clean) ?? ""
        let issuer = paramIssuer.isEmpty ? labelIssuer : paramIssuer
        try checkName(issuer)
        try checkName(account)

        let algorithm: OTPAlgorithm
        switch query["algorithm"]?.uppercased() {
        case nil, "SHA1": algorithm = .sha1
        case "SHA256": algorithm = .sha256
        case "SHA512": algorithm = .sha512
        default: throw QRImportError.unsupportedAlgorithm
        }

        var digits = 6
        if let text = query["digits"] {
            guard let value = Int(text), (6...8).contains(value) else { throw QRImportError.invalidDigits }
            digits = value
        }

        var period = 30
        if kind == .totp, let text = query["period"] {
            guard let value = Int(text), (1...3_600).contains(value) else { throw QRImportError.invalidPeriod }
            period = value
        }

        var counter: UInt64 = 0
        if kind == .hotp {
            guard let text = query["counter"], let value = UInt64(text) else { throw QRImportError.invalidCounter }
            counter = value
        }

        return Credential(issuer: issuer, account: account, secret: secret, kind: kind,
                          algorithm: algorithm, digits: digits, period: period, counter: counter)
    }

    /// Percent-decodes without turning `+` into a space: otpauth labels and Base32 never use form encoding.
    private static func decodePercent<S: StringProtocol>(_ text: S) -> String? {
        String(text).removingPercentEncoding
    }
}

/// Splits "Issuer:account" (an optional space after the colon is allowed) into its parts.
func splitLabel(_ label: String) -> (issuer: String, account: String) {
    guard let colon = label.firstIndex(of: ":") else { return ("", clean(label)) }
    return (clean(label[..<colon]), clean(label[label.index(after: colon)...]))
}

func clean<S: StringProtocol>(_ text: S) -> String {
    String(text).trimmingCharacters(in: .whitespacesAndNewlines)
}

func checkName(_ name: String) throws {
    guard name.utf8.count <= QRImport.maxNameBytes else { throw QRImportError.malformedCode }
}

// MARK: - Base32 (RFC 4648)

enum Base32 {
    static func decode(_ text: String) throws -> Data {
        var bits: UInt64 = 0
        var count = 0
        var output = Data()
        var sawPadding = false
        var symbols = 0
        for scalar in text.unicodeScalars {
            switch scalar {
            case " ", "-", "\t": continue
            case "=": sawPadding = true; continue
            default: break
            }
            guard !sawPadding else { throw QRImportError.invalidSecret }
            let value: UInt64
            switch scalar.value {
            case 65...90: value = UInt64(scalar.value - 65)        // A-Z
            case 97...122: value = UInt64(scalar.value - 97)       // a-z
            case 50...55: value = UInt64(scalar.value - 50 + 26)   // 2-7
            default: throw QRImportError.invalidSecret
            }
            symbols += 1
            bits = (bits << 5) | value
            count += 5
            if count >= 8 {
                count -= 8
                output.append(UInt8(truncatingIfNeeded: bits >> UInt64(count)))
                bits &= (1 << UInt64(count)) - 1
            }
            guard output.count <= QRImport.maxSecretBytes else { throw QRImportError.invalidSecret }
        }
        // Lengths 1, 3 and 6 mod 8 cannot come from whole bytes.
        guard !output.isEmpty, ![1, 3, 6].contains(symbols % 8) else { throw QRImportError.invalidSecret }
        return output
    }
}

// MARK: - otpauth-migration://

enum MigrationURI {
    static func data(from text: String) throws -> Data {
        guard let question = text.firstIndex(of: "?") else { throw QRImportError.malformedExport }
        let head = text[..<question].lowercased()
        guard head == "otpauth-migration://offline" else { throw QRImportError.malformedExport }
        var found: String?
        for pair in text[text.index(after: question)...].split(separator: "&") {
            let pieces = pair.split(separator: "=", maxSplits: 1, omittingEmptySubsequences: false)
            guard pieces.count == 2, pieces[0] == "data" else { continue }
            guard found == nil else { throw QRImportError.duplicateParameter }
            found = String(pieces[1])
        }
        guard var encoded = found?.removingPercentEncoding, !encoded.isEmpty else { throw QRImportError.malformedExport }
        // Some readers turn an unescaped "+" into a space; URL-safe Base64 is accepted too.
        encoded = encoded.replacingOccurrences(of: " ", with: "+")
            .replacingOccurrences(of: "-", with: "+")
            .replacingOccurrences(of: "_", with: "/")
        encoded += String(repeating: "=", count: (4 - encoded.count % 4) % 4)
        guard encoded.count <= (QRImport.maxExportBytes / 3 + 1) * 4,
              let data = Data(base64Encoded: encoded), !data.isEmpty else {
            throw QRImportError.malformedExport
        }
        return data
    }
}

/// The fields of Google Authenticator's MigrationPayload that Timewick needs. The schema is not
/// published by Google; unknown fields are skipped so later additions do not break reading.
struct MigrationPayload {
    var credentials: [Credential] = []
    var batchSize = 0
    var batchIndex = 0
    var batchID: Int64 = 0

    static func decode(_ data: Data) throws -> MigrationPayload {
        var payload = MigrationPayload()
        var reader = ProtoReader(Array(data))
        while let field = try reader.next() {
            switch (field.number, field.value) {
            case (1, .bytes(let bytes)):
                guard payload.credentials.count < QRImport.maxAccounts else { throw QRImportError.tooManyAccounts }
                payload.credentials.append(try credential(bytes))
            case (2, .varint(let value)):
                // Newer envelopes can contain the same OTP records. Validate their fields individually.
                _ = try smallInt(value)
            case (3, .varint(let value)): payload.batchSize = try smallInt(value)
            case (4, .varint(let value)): payload.batchIndex = try smallInt(value)
            case (5, .varint(let value)): payload.batchID = Int64(bitPattern: value)
            case (1, _), (2, _), (3, _), (4, _), (5, _): throw QRImportError.malformedExport
            default: continue
            }
        }
        return payload
    }

    private static func smallInt(_ value: UInt64) throws -> Int {
        guard value <= UInt64(Int32.max) else { throw QRImportError.malformedExport }
        return Int(value)
    }

    private static func credential(_ bytes: ArraySlice<UInt8>) throws -> Credential {
        var secret = Data()
        var name = ""
        var issuer = ""
        var algorithm: UInt64 = 0
        var digits: UInt64 = 0
        var type: UInt64 = 0
        var counter: UInt64 = 0
        var reader = ProtoReader(Array(bytes))
        while let field = try reader.next() {
            switch (field.number, field.value) {
            case (1, .bytes(let value)): secret = Data(value)
            case (2, .bytes(let value)): name = try text(value)
            case (3, .bytes(let value)): issuer = try text(value)
            case (4, .varint(let value)): algorithm = value
            case (5, .varint(let value)): digits = value
            case (6, .varint(let value)): type = value
            case (7, .varint(let value)): counter = value
            case (1...7, _): throw QRImportError.malformedExport
            default: continue
            }
        }

        guard !secret.isEmpty else { throw QRImportError.missingSecret }
        guard secret.count <= QRImport.maxSecretBytes else { throw QRImportError.invalidSecret }

        let otpAlgorithm: OTPAlgorithm
        switch algorithm {
        case 0, 1: otpAlgorithm = .sha1
        case 2: otpAlgorithm = .sha256
        case 3: otpAlgorithm = .sha512
        default: throw QRImportError.unsupportedAlgorithm   // 4 is MD5
        }
        let digitCount: Int
        switch digits {
        case 0, 1: digitCount = 6
        case 2: digitCount = 8
        default: throw QRImportError.invalidDigits
        }
        let kind: OTPKind
        switch type {
        case 0, 2: kind = .totp
        case 1: kind = .hotp
        default: throw QRImportError.unsupportedType
        }

        // The name is often "Issuer:account"; the issuer field wins when present.
        let (labelIssuer, account) = splitLabel(name)
        let finalIssuer = issuer.isEmpty ? labelIssuer : issuer
        return Credential(issuer: finalIssuer, account: account, secret: secret, kind: kind,
                          algorithm: otpAlgorithm, digits: digitCount, period: 30,
                          counter: kind == .hotp ? counter : 0)
    }

    private static func text(_ bytes: ArraySlice<UInt8>) throws -> String {
        guard bytes.count <= QRImport.maxNameBytes, let value = String(bytes: bytes, encoding: .utf8) else {
            throw QRImportError.malformedExport
        }
        return clean(value)
    }
}

/// A bounds-checked reader for the protobuf wire format: varints of at most 10 bytes, length-delimited
/// fields that must fit the buffer, fixed 32/64-bit fields skipped, groups refused.
struct ProtoReader {
    enum Value {
        case varint(UInt64)
        case bytes(ArraySlice<UInt8>)
        case fixed
    }

    private let buffer: [UInt8]
    private var offset = 0

    init(_ buffer: [UInt8]) {
        self.buffer = buffer
    }

    mutating func next() throws -> (number: Int, value: Value)? {
        guard offset < buffer.count else { return nil }
        let key = try varint()
        let number = key >> 3
        guard number > 0, number <= 536_870_911 else { throw QRImportError.malformedExport }
        switch key & 7 {
        case 0:
            return (Int(number), .varint(try varint()))
        case 1:
            try skip(8)
            return (Int(number), .fixed)
        case 2:
            let length = try varint()
            guard length <= UInt64(buffer.count - offset) else { throw QRImportError.malformedExport }
            let start = offset
            offset += Int(length)
            return (Int(number), .bytes(buffer[start..<offset]))
        case 5:
            try skip(4)
            return (Int(number), .fixed)
        default:
            throw QRImportError.malformedExport
        }
    }

    private mutating func varint() throws -> UInt64 {
        var result: UInt64 = 0
        for index in 0..<10 {
            guard offset < buffer.count else { throw QRImportError.malformedExport }
            let byte = buffer[offset]
            offset += 1
            // The tenth byte may only carry the top bit of a 64-bit value.
            if index == 9 && byte > 1 { throw QRImportError.malformedExport }
            result |= UInt64(byte & 0x7F) << UInt64(7 * index)
            if byte & 0x80 == 0 { return result }
        }
        throw QRImportError.malformedExport
    }

    private mutating func skip(_ count: Int) throws {
        guard buffer.count - offset >= count else { throw QRImportError.malformedExport }
        offset += count
    }
}
