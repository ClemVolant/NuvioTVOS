import Foundation
import XCTest
@testable import RenewalAgent

final class RenewalProcessLeaseTests: XCTestCase {
    func testSecondLeaseIsRejectedAndCanAcquireAfterRelease() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: dir) }
        let path = dir.appendingPathComponent("renewal.lock")
        var first: RenewalProcessLease? = try RenewalProcessLease(lockFile: path)
        XCTAssertNotNil(first)
        XCTAssertThrowsError(try RenewalProcessLease(lockFile: path)) {
            XCTAssertEqual($0 as? RenewalLeaseError, .alreadyHeld)
        }
        first = nil
        XCTAssertNoThrow(try RenewalProcessLease(lockFile: path))
    }

    func testSymlinkIsRejected() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: dir) }
        let target = dir.appendingPathComponent("target")
        XCTAssertTrue(FileManager.default.createFile(atPath: target.path, contents: nil))
        let link = dir.appendingPathComponent("renewal.lock")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: target)
        XCTAssertThrowsError(try RenewalProcessLease(lockFile: link)) {
            XCTAssertEqual($0 as? RenewalLeaseError, .unavailable)
        }
    }

    func testExistingFileAccessibleToOtherUsersIsRejected() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: dir) }
        let path = dir.appendingPathComponent("renewal.lock")
        XCTAssertTrue(FileManager.default.createFile(atPath: path.path, contents: nil))
        try FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: path.path)
        XCTAssertThrowsError(try RenewalProcessLease(lockFile: path)) {
            XCTAssertEqual($0 as? RenewalLeaseError, .unavailable)
        }
    }

    func testHardLinkedFileIsRejected() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: dir) }
        let path = dir.appendingPathComponent("renewal.lock")
        XCTAssertTrue(FileManager.default.createFile(atPath: path.path, contents: nil))
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: path.path)
        try FileManager.default.linkItem(at: path, to: dir.appendingPathComponent("other"))
        XCTAssertThrowsError(try RenewalProcessLease(lockFile: path)) {
            XCTAssertEqual($0 as? RenewalLeaseError, .unavailable)
        }
    }
}
