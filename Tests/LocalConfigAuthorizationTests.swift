import Foundation
import XCTest
@testable import Nuvio

final class LocalConfigAuthorizationTests: XCTestCase {
    func testOnlyExactSessionCookieIsAccepted() {
        let session = LocalConfigAuthorization(token: "test-token")
        XCTAssertEqual(session.pairingPath, "/connect/test-token")
        XCTAssertFalse(session.accepts(cookieHeader: nil))
        XCTAssertFalse(session.accepts(cookieHeader: "nuvio_config=wrong"))
        XCTAssertFalse(session.accepts(cookieHeader: "other=test-token"))
        XCTAssertFalse(session.accepts(cookieHeader: "nuvio_config=test-token-extra"))
        XCTAssertTrue(session.accepts(cookieHeader: "other=x; nuvio_config=test-token"))
        XCTAssertTrue(session.cookieHeader.contains("HttpOnly"))
        XCTAssertTrue(session.cookieHeader.contains("SameSite=Strict"))
        XCTAssertEqual(session.access(method: "GET", path: session.pairingPath, cookieHeader: nil), .pair)
        XCTAssertEqual(session.access(method: "GET", path: "/", cookieHeader: nil), .reject)
        XCTAssertEqual(session.access(method: "POST", path: "/", cookieHeader: nil), .reject)
        XCTAssertEqual(session.access(method: "POST", path: "/api/font", cookieHeader: "nuvio_config=test-token"), .authorized)
        XCTAssertEqual(session.access(method: "POST", path: session.pairingPath, cookieHeader: nil), .reject)
    }

    func testNegativeContentLengthIsRejected() {
        let request = Data("POST / HTTP/1.1\r\nContent-Length: -1\r\n\r\n".utf8)
        XCTAssertNil(HTTPRequest(request))
    }

    func testAmbiguousRequestFramingIsRejected() {
        let cases = [
            "Content-Length: nope",
            "Content-Length: 1\r\nContent-Length: 2",
            "Transfer-Encoding: chunked",
            "Content-Length: 1\r\nTransfer-Encoding: chunked"
        ]
        for header in cases {
            let request = Data("POST / HTTP/1.1\r\n\(header)\r\n\r\na".utf8)
            XCTAssertNil(HTTPRequest(request), "Must reject \(header)")
        }
        let valid = Data("POST / HTTP/1.1\r\nContent-Length: 1\r\n\r\na".utf8)
        XCTAssertEqual(HTTPRequest(valid)?.body, Data("a".utf8))
    }
}
