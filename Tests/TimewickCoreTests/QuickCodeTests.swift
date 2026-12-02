import XCTest
@testable import TimewickCore

final class QuickCodeTests: XCTestCase {
    // RFC 6238 test secret "12345678901234567890" in Base32. Six-digit SHA-1 codes are the last six of the RFC's eight.
    let rfcKey = "GEZDGNBVGY3TQOJQGEZDGNBVGY3TQOJQ"

    func testRFCVectorsWithTheUsualSettings() throws {
        let credential = try XCTUnwrap(Credential.quickCode(setupKey: rfcKey))
        XCTAssertEqual(credential.kind, .totp)
        XCTAssertEqual(credential.algorithm, .sha1)
        XCTAssertEqual(credential.digits, 6)
        XCTAssertEqual(credential.period, 30)
        let vectors: [(TimeInterval, String)] = [(59, "287082"), (1_111_111_109, "081804"), (1_234_567_890, "005924"),
                                                 (2_000_000_000, "279037"), (20_000_000_000, "353130")]
        for (time, code) in vectors {
            XCTAssertEqual(credential.code(at: Date(timeIntervalSince1970: time)), code, "T = \(time)")
        }
    }

    func testUsualFormattingIsAccepted() throws {
        let expected = try XCTUnwrap(Credential.quickCode(setupKey: rfcKey)).secret
        for typed in ["gezd gnbv gy3t qojq gezd gnbv gy3t qojq", "GEZD-GNBV-GY3T-QOJQ-GEZD-GNBV-GY3T-QOJQ",
                      "  GEZDGNBVGY3TQOJQ\nGEZDGNBVGY3TQOJQ\n", "GEZD\u{00A0}GNBV\tGY3T QOJQ GEZDGNBVGY3TQOJQ"] {
            XCTAssertEqual(Credential.quickCode(setupKey: typed)?.secret, expected, typed)
        }
        // Padding and short keys are fine, as they are for a QR import.
        XCTAssertEqual(Credential.quickCode(setupKey: "JBSWY3DPEHPK3PXP")?.secret.count, 10)
        XCTAssertEqual(Credential.quickCode(setupKey: "MFRA====")?.secret, Data("ab".utf8))
    }

    func testInvalidKeysGiveNothing() {
        for typed in ["", "   ", "GEZDGNBV1", "GEZD GNBV GY3T QOJ0", "A", "MFRA=A", String(repeating: "A", count: 216)] {
            XCTAssertNil(Credential.quickCode(setupKey: typed), typed)
        }
    }
}
