import XCTest
@testable import TimewickCore

final class OTPTests: XCTestCase {
    let timestamp: [TimeInterval] = [59, 1_111_111_109, 1_111_111_111, 1_234_567_890, 2_000_000_000, 20_000_000_000]

    func testRFC6238AppendixB() {
        let base = "12345678901234567890"
        let fixtures: [(OTPAlgorithm, String, [String])] = [
            (.sha1, base, ["94287082","07081804","14050471","89005924","69279037","65353130"]),
            (.sha256, base + "123456789012", ["46119246","68084774","67062674","91819424","90698825","77737706"]),
            (.sha512, base + base + base + "1234", ["90693936","25091201","99943326","93441116","38618901","47863826"])
        ]
        for (algorithm, secret, expected) in fixtures {
            let record = Credential(issuer: "RFC", account: "Example", secret: Data(secret.utf8), algorithm: algorithm, digits: 8)
            XCTAssertEqual(timestamp.map { record.code(at: Date(timeIntervalSince1970: $0)) }, expected)
        }
    }

    func testRFC4226AppendixD() {
        let expected = ["755224","287082","359152","969429","338314","254676","287922","162583","399871","520489"]
        var record = Credential(issuer: "RFC", account: "Example", secret: Data("12345678901234567890".utf8), kind: .hotp)
        for (index, value) in expected.enumerated() {
            record.counter = UInt64(index)
            XCTAssertEqual(record.code(at: .now), value)
        }
    }

    func testPeriodAndSevenDigits() {
        let record = Credential(issuer: "RFC", account: "Example", secret: Data("12345678901234567890".utf8), digits: 7, period: 60)
        XCTAssertEqual(record.code(at: Date(timeIntervalSince1970: 59.99)), "4755224")
        XCTAssertEqual(record.code(at: Date(timeIntervalSince1970: 60)), "4287082")
        XCTAssertEqual(record.fractionRemaining(at: Date(timeIntervalSince1970: 60)), 1)
    }
}
