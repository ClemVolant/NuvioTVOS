import Foundation
import XCTest
@testable import Nuvio

final class SecureFontDownloaderTests: XCTestCase {
    func testOnlyDirectHTTPSFontLinksAreAccepted() {
        XCTAssertNotNil(SecureFontDownloader.validatedURL("https://example.com/font.ttf"))
        XCTAssertNotNil(SecureFontDownloader.validatedURL("https://example.com/font.OTF?key=value"))
        for value in ["http://example.com/font.ttf", "https://example.com/font.zip",
                      "https://user:password@example.com/font.ttf",
                      "https://example.com/font.ttf#fragment", "https:///font.ttf", ""] {
            XCTAssertNil(SecureFontDownloader.validatedURL(value), value)
        }
    }
}
