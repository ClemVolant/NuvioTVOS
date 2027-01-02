import Foundation
#if canImport(Darwin)
import Darwin
#elseif canImport(Glibc)
import Glibc
#endif

public enum RenewalLeaseError: Error, Equatable {
    case unavailable
    case alreadyHeld
}

/// A separate process lease to prevent two hosts from renewing one installation at once.
/// Keep it alive while the one coordinator owns the installation. Every host must use the
/// same lock-file path in an owner-protected directory; the lock file must not be deleted.
/// This does not prevent two coordinators inside a process from sharing one lease.
public final class RenewalProcessLease: @unchecked Sendable {
    private let descriptor: Int32

    public init(lockFile: URL) throws {
        guard lockFile.isFileURL else { throw RenewalLeaseError.unavailable }
        let fd = open(lockFile.path, O_RDWR | O_CREAT | O_CLOEXEC | O_NOFOLLOW, mode_t(0o600))
        guard fd >= 0 else { throw RenewalLeaseError.unavailable }
        var metadata = stat()
        // Refuse an existing file another user can replace, open, or share through a hard link.
        // This supplements, but does not replace, the owner-protected directory requirement.
        guard fstat(fd, &metadata) == 0,
              (metadata.st_mode & mode_t(S_IFMT)) == mode_t(S_IFREG),
              metadata.st_uid == geteuid(), metadata.st_nlink == 1,
              (metadata.st_mode & mode_t(0o077)) == 0 else {
            close(fd)
            throw RenewalLeaseError.unavailable
        }
        guard flock(fd, LOCK_EX | LOCK_NB) == 0 else {
            let reason = errno
            close(fd)
            if reason == EWOULDBLOCK || reason == EAGAIN { throw RenewalLeaseError.alreadyHeld }
            throw RenewalLeaseError.unavailable
        }
        descriptor = fd
    }

    deinit { close(descriptor) }
}
