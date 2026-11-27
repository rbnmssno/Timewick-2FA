import XCTest
@testable import TimewickCore

/// All fixtures are synthetic: made-up secrets and names, export payloads built by the encoder below.
final class QRImportTests: XCTestCase {
    // "12345678901234567890", the RFC 4226/6238 test secret.
    private let rfcSecret = Data("12345678901234567890".utf8)
    private let rfcBase32 = "GEZDGNBVGY3TQOJQGEZDGNBVGY3TQOJQ"

    // MARK: otpauth://

    func testPlainTOTPWithDefaults() throws {
        var importer = QRImport()
        let result = try XCTUnwrap(importer.ingest("otpauth://totp/Example:alice@example.com?secret=\(rfcBase32)&issuer=Example"))
        XCTAssertEqual(result.count, 1)
        let credential = result[0]
        XCTAssertEqual(credential.issuer, "Example")
        XCTAssertEqual(credential.account, "alice@example.com")
        XCTAssertEqual(credential.secret, rfcSecret)
        XCTAssertEqual(credential.kind, .totp)
        XCTAssertEqual(credential.algorithm, .sha1)
        XCTAssertEqual(credential.digits, 6)
        XCTAssertEqual(credential.period, 30)
        XCTAssertEqual(importer.received, 0)
        XCTAssertEqual(importer.total, 0)
    }

    func testTOTPParametersAndEncodedLabel() throws {
        var importer = QRImport()
        let uri = "OTPAUTH://TOTP/ACME%20Co:%20j%C3%BCrgen%2Bwork@example.com?SECRET=gezd gnbv-gy3tqojq&algorithm=sha512&digits=8&period=60"
        let credential = try XCTUnwrap(importer.ingest(uri)?.first)
        XCTAssertEqual(credential.issuer, "ACME Co")
        XCTAssertEqual(credential.account, "jürgen+work@example.com")
        XCTAssertEqual(credential.secret, Data("1234567890".utf8))
        XCTAssertEqual(credential.algorithm, .sha512)
        XCTAssertEqual(credential.digits, 8)
        XCTAssertEqual(credential.period, 60)
    }

    func testIssuerParameterWinsAndLabelWithoutIssuer() throws {
        var importer = QRImport()
        let a = try XCTUnwrap(importer.ingest("otpauth://totp/Old:bob?secret=\(rfcBase32)&issuer=New")?.first)
        XCTAssertEqual(a.issuer, "New")
        XCTAssertEqual(a.account, "bob")
        let b = try XCTUnwrap(importer.ingest("otpauth://totp/bob?secret=\(rfcBase32)")?.first)
        XCTAssertEqual(b.issuer, "")
        XCTAssertEqual(b.account, "bob")
    }

    func testHOTPNeedsCounter() throws {
        var importer = QRImport()
        let credential = try XCTUnwrap(importer.ingest("otpauth://hotp/Example:carol?secret=\(rfcBase32)&counter=42")?.first)
        XCTAssertEqual(credential.kind, .hotp)
        XCTAssertEqual(credential.counter, 42)
        XCTAssertThrowsError(try importer.ingest("otpauth://hotp/Example:carol?secret=\(rfcBase32)")) {
            XCTAssertEqual($0 as? QRImportError, .invalidCounter)
        }
    }

    func testRejectedURIs() {
        let cases: [(String, QRImportError)] = [
            ("https://example.com", .notAnAuthenticatorCode),
            ("otpauth://steam/x?secret=\(rfcBase32)", .unsupportedType),
            ("otpauth://totp", .malformedCode),
            ("otpauth://totp/x?issuer=a", .missingSecret),
            ("otpauth://totp/x?secret=", .missingSecret),
            ("otpauth://totp/x?secret=ABC1", .invalidSecret),
            ("otpauth://totp/x?secret=A", .invalidSecret),
            ("otpauth://totp/x?secret=AB=CD", .invalidSecret),
            ("otpauth://totp/x?secret=\(rfcBase32)&algorithm=MD5", .unsupportedAlgorithm),
            ("otpauth://totp/x?secret=\(rfcBase32)&digits=5", .invalidDigits),
            ("otpauth://totp/x?secret=\(rfcBase32)&digits=six", .invalidDigits),
            ("otpauth://totp/x?secret=\(rfcBase32)&period=0", .invalidPeriod),
            ("otpauth://totp/x?secret=\(rfcBase32)&period=-30", .invalidPeriod),
            ("otpauth://totp/x?secret=\(rfcBase32)&secret=\(rfcBase32)", .duplicateParameter),
            ("otpauth://totp/x?secret=" + String(repeating: "A", count: 400), .invalidSecret),
            ("otpauth://totp/x?secret=" + String(repeating: "A", count: 5_000), .tooLarge),
        ]
        for (uri, expected) in cases {
            var importer = QRImport()
            XCTAssertThrowsError(try importer.ingest(uri), uri.prefix(60).description) { error in
                XCTAssertEqual(error as? QRImportError, expected, uri.prefix(60).description)
            }
        }
    }

    func testErrorTextNeverEchoesInput() {
        var importer = QRImport()
        let uri = "otpauth://totp/Secretive:dave?secret=\(rfcBase32)&digits=9"
        XCTAssertThrowsError(try importer.ingest(uri)) { error in
            let text = error.localizedDescription
            XCTAssertFalse(text.contains(rfcBase32))
            XCTAssertFalse(text.contains("Secretive"))
            XCTAssertFalse(text.contains("otpauth"))
        }
    }

    // MARK: otpauth-migration://

    func testSinglePartExport() throws {
        var importer = QRImport()
        let uri = Export.uri(accounts: [
            .init(secret: rfcSecret, name: "Example:erin@example.com", issuer: "Example"),
            .init(secret: Data([1, 2, 3, 4, 5]), name: "Other:frank", issuer: "", algorithm: 2, digits: 2),
            .init(secret: Data([9, 9, 9, 9]), name: "grace", issuer: "Counter", type: 1, counter: 7),
        ], size: 1, index: 0, id: 11)
        let result = try XCTUnwrap(importer.ingest(uri))
        XCTAssertEqual(result.count, 3)
        XCTAssertEqual(result[0].issuer, "Example")
        XCTAssertEqual(result[0].account, "erin@example.com")
        XCTAssertEqual(result[0].secret, rfcSecret)
        XCTAssertEqual(result[0].kind, .totp)
        XCTAssertEqual(result[1].issuer, "Other")
        XCTAssertEqual(result[1].account, "frank")
        XCTAssertEqual(result[1].algorithm, .sha256)
        XCTAssertEqual(result[1].digits, 8)
        XCTAssertEqual(result[2].kind, .hotp)
        XCTAssertEqual(result[2].counter, 7)
        XCTAssertEqual(result[2].issuer, "Counter")
        XCTAssertEqual(importer.total, 0)
    }

    func testExportWithoutBatchFieldsCountsAsOnePart() throws {
        var importer = QRImport()
        let uri = Export.uri(accounts: [.init(secret: rfcSecret, name: "solo", issuer: "")], size: nil, index: nil, id: nil)
        XCTAssertEqual(try importer.ingest(uri)?.count, 1)
    }

    func testOutOfOrderPartsRepeatsAndCleanup() throws {
        var importer = QRImport()
        let parts = (0..<3).map { index in
            Export.uri(accounts: [.init(secret: Data([UInt8(index + 1), 2, 3, 4]), name: "Svc\(index):user", issuer: "")],
                       size: 3, index: index, id: 77)
        }
        XCTAssertNil(try importer.ingest(parts[2]))
        XCTAssertEqual(importer.received, 1)
        XCTAssertEqual(importer.total, 3)

        XCTAssertNil(try importer.ingest(parts[2]))          // the same QR again
        XCTAssertEqual(importer.received, 1)

        XCTAssertNil(try importer.ingest(parts[0]))
        XCTAssertEqual(importer.received, 2)

        let result = try XCTUnwrap(importer.ingest(parts[1]))
        XCTAssertEqual(result.map(\.issuer), ["Svc0", "Svc1", "Svc2"])  // export order, not scan order
        XCTAssertEqual(importer.received, 0)
        XCTAssertEqual(importer.total, 0)

        // A finished export leaves nothing behind: its parts start a new import.
        XCTAssertNil(try importer.ingest(parts[0]))
        XCTAssertEqual(importer.received, 1)
    }

    func testErrorsKeepProgress() throws {
        var importer = QRImport()
        let first = Export.uri(accounts: [.init(secret: rfcSecret, name: "A:a", issuer: "")], size: 2, index: 0, id: 5)
        XCTAssertNil(try importer.ingest(first))

        XCTAssertThrowsError(try importer.ingest("otpauth-migration://offline?data=%%%")) {
            XCTAssertEqual($0 as? QRImportError, .malformedExport)
        }
        XCTAssertThrowsError(try importer.ingest("otpauth://totp/x?secret=\(rfcBase32)")) {
            XCTAssertEqual($0 as? QRImportError, .exportInProgress)
        }
        XCTAssertThrowsError(try importer.ingest("not a code")) {
            XCTAssertEqual($0 as? QRImportError, .notAnAuthenticatorCode)
        }
        XCTAssertEqual(importer.received, 1)
        XCTAssertEqual(importer.total, 2)

        let second = Export.uri(accounts: [.init(secret: rfcSecret, name: "B:b", issuer: "")], size: 2, index: 1, id: 5)
        XCTAssertEqual(try importer.ingest(second)?.map(\.issuer), ["A", "B"])
    }

    func testDifferentExportAndConflictNeedStartOver() throws {
        var importer = QRImport()
        XCTAssertNil(try importer.ingest(Export.uri(accounts: [.init(secret: rfcSecret, name: "A:a", issuer: "")], size: 2, index: 0, id: 1)))

        let otherExport = Export.uri(accounts: [.init(secret: rfcSecret, name: "Z:z", issuer: "")], size: 2, index: 1, id: 2)
        XCTAssertThrowsError(try importer.ingest(otherExport)) { XCTAssertEqual($0 as? QRImportError, .differentExport) }

        let otherSize = Export.uri(accounts: [.init(secret: rfcSecret, name: "Z:z", issuer: "")], size: 3, index: 1, id: 1)
        XCTAssertThrowsError(try importer.ingest(otherSize)) { XCTAssertEqual($0 as? QRImportError, .differentExport) }

        let conflicting = Export.uri(accounts: [.init(secret: Data([7, 7, 7, 7]), name: "A:a", issuer: "")], size: 2, index: 0, id: 1)
        XCTAssertThrowsError(try importer.ingest(conflicting)) { XCTAssertEqual($0 as? QRImportError, .conflictingPart) }
        XCTAssertEqual(importer.received, 1)

        importer.startOver()
        XCTAssertEqual(importer.received, 0)
        XCTAssertEqual(importer.total, 0)
        XCTAssertNil(try importer.ingest(otherExport))
        XCTAssertEqual(importer.total, 2)
    }

    func testExportEncodingVariants() throws {
        // Unescaped "+" read back as a space, URL-safe alphabet and missing padding are all accepted.
        let accounts: [Export.Account] = [.init(secret: Data([0xFB, 0xFF, 0xFE, 0x3E, 0x3F]), name: "V:v", issuer: "")]
        let base64 = Export.payload(accounts: accounts, size: 1, index: 0, id: 3).base64EncodedString()
        XCTAssertTrue(base64.contains("+") || base64.contains("/"))
        let variants = [
            base64.replacingOccurrences(of: "+", with: " "),
            base64.replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_"),
            base64.trimmingCharacters(in: CharacterSet(charactersIn: "=")),
        ]
        for variant in variants {
            var importer = QRImport()
            let result = try importer.ingest("otpauth-migration://offline?data=" + variant)
            XCTAssertEqual(result?.first?.secret, accounts[0].secret)
        }
    }

    func testUnknownFieldsAreSkipped() throws {
        var payload = Export.payload(accounts: [.init(secret: rfcSecret, name: "U:u", issuer: "")], size: 1, index: 0, id: 9)
        payload.append(contentsOf: Proto.varint(field: 99, 12345))       // future varint
        payload.append(contentsOf: Proto.bytes(field: 100, [1, 2, 3]))   // future message
        payload.append(contentsOf: [0x0D << 3 | 5, 1, 2, 3, 4])          // fixed32 field 13
        var importer = QRImport()
        XCTAssertEqual(try importer.ingest(Export.uri(payload))?.count, 1)
    }

    func testCompatibleAccountsAcrossExportVersions() throws {
        let account = Export.Account(secret: rfcSecret, name: "Demo", issuer: "")
        for version: UInt64? in [nil, 0, 1, 2, 42] {
            var importer = QRImport()
            let bytes = Export.payload(accounts: [account], size: 1, index: 0, id: 11, version: version)
            let record = try XCTUnwrap(importer.ingest(Export.uri(bytes))?.first)
            XCTAssertEqual(record.code(at: Date(timeIntervalSince1970: 59)), "287082")
        }
    }

    func testNewerMultipartExportKeepsProgressOnUnsupportedAccount() throws {
        func part(_ index: Int, algorithm: UInt64 = 1) -> String {
            let account = Export.Account(secret: rfcSecret, name: "Account \(index)", issuer: "", algorithm: algorithm)
            return Export.uri(Export.payload(accounts: [account], size: 2, index: index, id: 11, version: 2))
        }
        var importer = QRImport()
        XCTAssertNil(try importer.ingest(part(1)))
        XCTAssertNil(try importer.ingest(part(1)))
        XCTAssertThrowsError(try importer.ingest(part(0, algorithm: 4))) {
            XCTAssertEqual($0 as? QRImportError, .unsupportedAlgorithm)
        }
        XCTAssertEqual(importer.received, 1)
        XCTAssertEqual(try importer.ingest(part(0))?.map(\.account), ["Account 0", "Account 1"])
    }

    func testRejectedExports() {
        let good = Export.Account(secret: rfcSecret, name: "A:a", issuer: "")
        var truncated = Export.payload(accounts: [good], size: 1, index: 0, id: 1)
        truncated.removeLast(3)
        let cases: [(Data, QRImportError)] = [
            (Export.payload(accounts: [.init(secret: rfcSecret, name: "A:a", issuer: "", algorithm: 4)], size: 1, index: 0, id: 1), .unsupportedAlgorithm),
            (Export.payload(accounts: [.init(secret: rfcSecret, name: "A:a", issuer: "", digits: 3)], size: 1, index: 0, id: 1), .invalidDigits),
            (Export.payload(accounts: [.init(secret: rfcSecret, name: "A:a", issuer: "", type: 5)], size: 1, index: 0, id: 1), .unsupportedType),
            (Export.payload(accounts: [.init(secret: Data(), name: "A:a", issuer: "")], size: 1, index: 0, id: 1), .missingSecret),
            (Export.payload(accounts: [.init(secret: Data(repeating: 1, count: 200), name: "A:a", issuer: "")], size: 1, index: 0, id: 1), .invalidSecret),
            (Export.payload(accounts: [good], size: 2, index: 2, id: 1), .malformedExport),
            (Export.payload(accounts: [good], size: 500, index: 0, id: 1), .malformedExport),
            (Export.payload(accounts: [], size: 1, index: 0, id: 1), .emptyExport),
            (truncated, .malformedExport),
            (Data([0x0A, 0xFF, 0xFF, 0xFF, 0xFF, 0x0F]), .malformedExport),                 // length past the end
            (Data([0x18] + Array(repeating: 0xFF, count: 10) + [0x01]), .malformedExport),   // 11-byte varint
            (Data([0x0B, 0x0C]), .malformedExport),                                         // group
            (Data([0x08, 0x01]), .malformedExport),                                         // field 1 as varint
            (Data(Proto.bytes(field: 2, [1])), .malformedExport),                           // version as bytes
            (Export.payload(accounts: [good], size: 1, index: 0, id: 1, version: .max), .malformedExport),
        ]
        for (index, (payload, expected)) in cases.enumerated() {
            var importer = QRImport()
            XCTAssertThrowsError(try importer.ingest(Export.uri(payload)), "case \(index)") { error in
                XCTAssertEqual(error as? QRImportError, expected, "case \(index)")
            }
        }
        var importer = QRImport()
        XCTAssertThrowsError(try importer.ingest("otpauth-migration://offline?data=")) { XCTAssertEqual($0 as? QRImportError, .malformedExport) }
        XCTAssertThrowsError(try importer.ingest("otpauth-migration://online?data=AAAA")) { XCTAssertEqual($0 as? QRImportError, .malformedExport) }
        XCTAssertThrowsError(try importer.ingest("otpauth-migration://offline")) { XCTAssertEqual($0 as? QRImportError, .malformedExport) }
    }

    func testBadUTF8NameIsRejected() {
        var account = Proto.bytes(field: 1, Array(rfcSecret))
        account += Proto.bytes(field: 2, [0xC3, 0x28])
        let payload = Data(Proto.bytes(field: 1, account) + Proto.varint(field: 3, 1))
        var importer = QRImport()
        XCTAssertThrowsError(try importer.ingest(Export.uri(payload))) { XCTAssertEqual($0 as? QRImportError, .malformedExport) }
    }
}

// MARK: - Synthetic export encoder

private enum Proto {
    static func rawVarint(_ value: UInt64) -> [UInt8] {
        var value = value
        var out: [UInt8] = []
        repeat {
            var byte = UInt8(value & 0x7F)
            value >>= 7
            if value != 0 { byte |= 0x80 }
            out.append(byte)
        } while value != 0
        return out
    }

    static func varint(field: Int, _ value: UInt64) -> [UInt8] {
        rawVarint(UInt64(field << 3)) + rawVarint(value)
    }

    static func bytes(field: Int, _ value: [UInt8]) -> [UInt8] {
        rawVarint(UInt64(field << 3 | 2)) + rawVarint(UInt64(value.count)) + value
    }
}

private enum Export {
    struct Account {
        var secret: Data
        var name: String
        var issuer: String
        var algorithm: UInt64 = 1
        var digits: UInt64 = 1
        var type: UInt64 = 2
        var counter: UInt64 = 0
    }

    static func payload(accounts: [Account], size: Int?, index: Int?, id: Int64?, version: UInt64? = 1) -> Data {
        var out: [UInt8] = []
        for account in accounts {
            var message = Proto.bytes(field: 1, Array(account.secret))
            message += Proto.bytes(field: 2, Array(account.name.utf8))
            if !account.issuer.isEmpty { message += Proto.bytes(field: 3, Array(account.issuer.utf8)) }
            message += Proto.varint(field: 4, account.algorithm)
            message += Proto.varint(field: 5, account.digits)
            message += Proto.varint(field: 6, account.type)
            if account.counter != 0 { message += Proto.varint(field: 7, account.counter) }
            out += Proto.bytes(field: 1, message)
        }
        if let version { out += Proto.varint(field: 2, version) }
        if let size { out += Proto.varint(field: 3, UInt64(size)) }
        if let index { out += Proto.varint(field: 4, UInt64(index)) }
        if let id { out += Proto.varint(field: 5, UInt64(bitPattern: id)) }
        return Data(out)
    }

    static func uri(_ payload: Data) -> String {
        let encoded = payload.base64EncodedString()
            .addingPercentEncoding(withAllowedCharacters: CharacterSet(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789"))!
        return "otpauth-migration://offline?data=" + encoded
    }

    static func uri(accounts: [Account], size: Int?, index: Int?, id: Int64?) -> String {
        uri(payload(accounts: accounts, size: size, index: index, id: id))
    }
}
