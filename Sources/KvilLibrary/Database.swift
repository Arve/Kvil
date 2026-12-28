import Foundation
import SQLite3

public struct DatabaseError: Error, CustomStringConvertible {
    public let description: String
}

enum SQLValue: Equatable, Sendable {
    case null
    case integer(Int64)
    case real(Double)
    case text(String)
    case blob(Data)
}

protocol SQLConvertible { var sql: SQLValue { get } }
extension Int64: SQLConvertible { var sql: SQLValue { .integer(self) } }
extension Int: SQLConvertible { var sql: SQLValue { .integer(Int64(self)) } }
extension Bool: SQLConvertible { var sql: SQLValue { .integer(self ? 1 : 0) } }
extension Double: SQLConvertible { var sql: SQLValue { .real(self) } }
extension String: SQLConvertible { var sql: SQLValue { .text(self) } }
extension Data: SQLConvertible { var sql: SQLValue { .blob(self) } }
extension Optional: SQLConvertible where Wrapped: SQLConvertible {
    var sql: SQLValue { self?.sql ?? .null }
}

/// The current row of a query. Only valid inside the row closure.
struct Row {
    fileprivate let statement: OpaquePointer

    func isNull(_ i: Int32) -> Bool { sqlite3_column_type(statement, i) == SQLITE_NULL }
    func int64(_ i: Int32) -> Int64 { sqlite3_column_int64(statement, i) }
    func int(_ i: Int32) -> Int { Int(int64(i)) }
    func bool(_ i: Int32) -> Bool { int64(i) != 0 }
    func double(_ i: Int32) -> Double { sqlite3_column_double(statement, i) }
    func string(_ i: Int32) -> String {
        sqlite3_column_text(statement, i).map { String(cString: $0) } ?? ""
    }
    func data(_ i: Int32) -> Data {
        sqlite3_column_blob(statement, i).map {
            Data(bytes: $0, count: Int(sqlite3_column_bytes(statement, i)))
        } ?? Data()
    }
    func optionalInt(_ i: Int32) -> Int? { isNull(i) ? nil : int(i) }
    func optionalInt64(_ i: Int32) -> Int64? { isNull(i) ? nil : int64(i) }
    func optionalDouble(_ i: Int32) -> Double? { isNull(i) ? nil : double(i) }
    func optionalData(_ i: Int32) -> Data? { isNull(i) ? nil : data(i) }
    func optionalString(_ i: Int32) -> String? { isNull(i) ? nil : string(i) }
}

/// A thin wrapper around one SQLite connection. Not thread-safe: its owner isolates it.
final class Database {
    private let handle: OpaquePointer
    private var statements: [String: OpaquePointer] = [:]

    init(path: String) throws {
        var opened: OpaquePointer?
        let flags = SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE | SQLITE_OPEN_FULLMUTEX
        let status = sqlite3_open_v2(path, &opened, flags, nil)
        guard status == SQLITE_OK, let opened else {
            let message = opened.map { String(cString: sqlite3_errmsg($0)) } ?? "error \(status)"
            sqlite3_close_v2(opened)
            throw DatabaseError(description: "Cannot open the library database: \(message)")
        }
        handle = opened
        sqlite3_busy_timeout(handle, 5000)
        try script(
            "PRAGMA journal_mode = WAL; PRAGMA synchronous = NORMAL; PRAGMA foreign_keys = ON;")
    }

    deinit {
        for statement in statements.values { sqlite3_finalize(statement) }
        sqlite3_close_v2(handle)
    }

    func script(_ sql: String) throws {
        guard sqlite3_exec(handle, sql, nil, nil, nil) == SQLITE_OK else { throw failure(sql) }
    }

    func run(_ sql: String, _ values: any SQLConvertible...) throws {
        try execute(sql, values) { _ in }
    }

    func query<T>(
        _ sql: String, _ values: any SQLConvertible..., row: (Row) throws -> T
    ) throws -> [T] {
        var result: [T] = []
        try execute(sql, values) { result.append(try row($0)) }
        return result
    }

    var lastInsertID: Int64 { sqlite3_last_insert_rowid(handle) }
    var totalChanges: Int { Int(sqlite3_total_changes64(handle)) }

    func transaction<T>(_ body: () throws -> T) throws -> T {
        try script("BEGIN IMMEDIATE")
        do {
            let result = try body()
            try script("COMMIT")
            return result
        } catch {
            try? script("ROLLBACK")
            throw error
        }
    }

    private func execute(
        _ sql: String, _ values: [any SQLConvertible], row: (Row) throws -> Void
    ) throws {
        let statement = try prepared(sql)
        defer {
            sqlite3_reset(statement)
            sqlite3_clear_bindings(statement)
        }
        for (index, value) in values.enumerated() {
            let position = Int32(index + 1)
            let status =
                switch value.sql {
                case .null: sqlite3_bind_null(statement, position)
                case .integer(let number): sqlite3_bind_int64(statement, position, number)
                case .real(let number): sqlite3_bind_double(statement, position, number)
                case .text(let text):
                    sqlite3_bind_text(
                        statement, position, text, -1,
                        unsafeBitCast(-1, to: sqlite3_destructor_type.self))
                case .blob(let data):
                    data.withUnsafeBytes {
                        sqlite3_bind_blob(
                            statement, position, $0.baseAddress, Int32($0.count),
                            unsafeBitCast(-1, to: sqlite3_destructor_type.self))
                    }
                }
            guard status == SQLITE_OK else { throw failure(sql) }
        }
        while true {
            switch sqlite3_step(statement) {
            case SQLITE_ROW: try row(Row(statement: statement))
            case SQLITE_DONE: return
            default: throw failure(sql)
            }
        }
    }

    private func prepared(_ sql: String) throws -> OpaquePointer {
        if let cached = statements[sql] { return cached }
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(handle, sql, -1, &statement, nil) == SQLITE_OK, let statement
        else { throw failure(sql) }
        statements[sql] = statement
        return statement
    }

    private func failure(_ sql: String) -> DatabaseError {
        DatabaseError(
            description: "Library database error: \(String(cString: sqlite3_errmsg(handle))) [\(sql.prefix(80))]")
    }
}
