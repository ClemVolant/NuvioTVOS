import Foundation
import CSQLite

public enum RenewalStoreError: Error, Equatable {
    case databaseFailure
    case stateMissing
    case invalidState
}

// Used only inside the store actor. The wrapper owns and closes the SQLite handle.
private final class RenewalDatabase: @unchecked Sendable {
    let handle: OpaquePointer
    init(path: String) throws {
        var db: OpaquePointer?
        guard sqlite3_open_v2(path, &db, SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE | SQLITE_OPEN_FULLMUTEX, nil) == SQLITE_OK,
              let db else {
            if let db { sqlite3_close(db) }
            throw RenewalStoreError.databaseFailure
        }
        handle = db
    }
    deinit { sqlite3_close(handle) }
}

/// A state store for an explicitly selected local database. No accounts or devices are accessed.
/// SQLite serializes each write and FULL synchronous commits protect it against interruption.
/// The host must enforce a single coordinator across processes and protect the parent directory.
/// Opening an empty database does not create an initial state; load fails until explicitly saved.
public actor SQLiteRenewalStateStore: RenewalStateStore {
    private let database: RenewalDatabase

    public init(databaseURL: URL) throws {
        guard databaseURL.isFileURL else { throw RenewalStoreError.databaseFailure }
        let db = try RenewalDatabase(path: databaseURL.path)
        guard sqlite3_exec(db.handle, "PRAGMA synchronous=FULL; PRAGMA journal_mode=DELETE; CREATE TABLE IF NOT EXISTS renewal_state (id INTEGER PRIMARY KEY CHECK(id=1), snapshot BLOB NOT NULL);", nil, nil, nil) == SQLITE_OK else {
            throw RenewalStoreError.databaseFailure
        }
        database = db
    }

    public func load() async throws -> RenewalState {
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(database.handle, "SELECT snapshot FROM renewal_state WHERE id=1", -1, &stmt, nil) == SQLITE_OK,
              let stmt else { throw RenewalStoreError.databaseFailure }
        defer { sqlite3_finalize(stmt) }
        let result = sqlite3_step(stmt)
        guard result != SQLITE_DONE else { throw RenewalStoreError.stateMissing }
        guard result == SQLITE_ROW, sqlite3_column_type(stmt, 0) == SQLITE_BLOB,
              let bytes = sqlite3_column_blob(stmt, 0) else { throw RenewalStoreError.databaseFailure }
        let length = Int(sqlite3_column_bytes(stmt, 0))
        guard length > 0, length <= 65_536 else { throw RenewalStoreError.invalidState }
        let data = Data(bytes: bytes, count: length)
        do { return try JSONDecoder().decode(RenewalStateSnapshot.self, from: data).restore() }
        catch { throw RenewalStoreError.invalidState }
    }

    public func save(_ state: RenewalState) async throws {
        _ = try write(state, onlyIfMissing: false)
    }

    /// Atomically initializes missing state without replacing an existing record.
    public func initializeIfMissing(_ state: RenewalState) async throws -> Bool {
        try write(state, onlyIfMissing: true)
    }

    private func write(_ state: RenewalState, onlyIfMissing: Bool) throws -> Bool {
        let snapshot = RenewalStateSnapshot(state: state)
        do { _ = try snapshot.restore() } catch { throw RenewalStoreError.invalidState }
        let data: Data
        do { data = try JSONEncoder().encode(snapshot) } catch { throw RenewalStoreError.invalidState }
        var stmt: OpaquePointer?
        let command = onlyIfMissing ?
            "INSERT OR IGNORE INTO renewal_state (id, snapshot) VALUES (1, ?)" :
            "INSERT OR REPLACE INTO renewal_state (id, snapshot) VALUES (1, ?)"
        guard sqlite3_prepare_v2(database.handle, command, -1, &stmt, nil) == SQLITE_OK,
              let stmt else { throw RenewalStoreError.databaseFailure }
        defer { sqlite3_finalize(stmt) }
        let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
        let bound = data.withUnsafeBytes { bytes in
            sqlite3_bind_blob(stmt, 1, bytes.baseAddress, Int32(bytes.count), transient)
        }
        guard bound == SQLITE_OK, sqlite3_step(stmt) == SQLITE_DONE else {
            throw RenewalStoreError.databaseFailure
        }
        return sqlite3_changes(database.handle) == 1
    }
}
