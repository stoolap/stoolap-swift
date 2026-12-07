// Copyright 2025 Stoolap Contributors
//
// Licensed under the Apache License, Version 2.0 (the "License");
// you may not use this file except in compliance with the License.
// You may obtain a copy of the License at
//
//     http://www.apache.org/licenses/LICENSE-2.0
//
// Unless required by applicable law or agreed to in writing, software
// distributed under the License is distributed on an "AS IS" BASIS,
// WITHOUT WARRANTIES OR CONDITIONS OF ANY KIND, either express or implied.
// See the License for the specific language governing permissions and
// limitations under the License.

import CStoolap
import Foundation

/// Errors raised by the Stoolap driver.
public struct StoolapError: Error, CustomStringConvertible, Sendable {
    /// What failed, read from the engine's message. The raw value is the
    /// engine's own name for the kind, such as `write_conflict`.
    public enum Kind: String, Sendable {
        case writeConflict = "write_conflict"
        case transactionAborted = "transaction_aborted"
        case schemaChanged = "schema_changed"
        case viewOvertaken = "view_overtaken"
        case tableReadOnly = "table_read_only"
        case notNullConstraint = "not_null_constraint"
        case primaryKeyConstraint = "primary_key_constraint"
        case uniqueConstraint = "unique_constraint"
        case checkConstraintViolation = "check_constraint_violation"
        case tableCheckViolation = "table_check_violation"
        case foreignKeyViolation = "foreign_key_violation"
        /// Any other error, from the engine or from the driver.
        case other
    }

    public let message: String
    public let kind: Kind

    public init(_ message: String) {
        self.message = message
        kind = Self.kind(of: message)
    }

    public var description: String {
        message
    }

    /// Whether running the work again may succeed: another transaction's
    /// write was in the way, or the statement's view was overtaken. After a
    /// failed COMMIT, run the whole transaction again from a new `begin()`.
    public var isRetryable: Bool {
        switch kind {
        case .writeConflict, .transactionAborted, .schemaChanged, .viewOvertaken: return true
        default: return false
        }
    }

    private static func kind(of message: String) -> Kind {
        if message.hasPrefix("write conflict: ") { return .writeConflict }
        if message == "transaction aborted" { return .transactionAborted }
        if message.hasPrefix("table '") && message.hasSuffix("' schema changed; retry the statement") {
            return .schemaChanged
        }
        if message == "a truncate or drop overtook the statement's view; retry the statement" { return .viewOvertaken }
        if message.hasPrefix("table '") && message.contains("' is read-only: ") { return .tableReadOnly }
        if message.hasPrefix("not null constraint failed for column ") { return .notNullConstraint }
        if message.hasPrefix("primary key constraint failed with ") { return .primaryKeyConstraint }
        if message.hasPrefix("unique constraint failed for index ") { return .uniqueConstraint }
        if message.hasPrefix("CHECK constraint failed for column ") { return .checkConstraintViolation }
        if message.hasPrefix("CHECK constraint failed for table ") { return .tableCheckViolation }
        if message.hasPrefix("foreign key constraint violation: ") { return .foreignKeyViolation }
        return .other
    }

    /// Read the error message attached to a database handle.
    @usableFromInline
    static func from(db: OpaquePointer) -> StoolapError {
        if let cstr = stoolap_errmsg(db) {
            let msg = String(cString: cstr)
            if !msg.isEmpty {
                return StoolapError(msg)
            }
        }
        return StoolapError("unknown database error")
    }

    /// Read the error message attached to a prepared statement handle.
    @usableFromInline
    static func from(stmt: OpaquePointer) -> StoolapError {
        if let cstr = stoolap_stmt_errmsg(stmt) {
            let msg = String(cString: cstr)
            if !msg.isEmpty {
                return StoolapError(msg)
            }
        }
        return StoolapError("unknown statement error")
    }

    /// Read the error message attached to a transaction handle.
    @usableFromInline
    static func from(tx: OpaquePointer) -> StoolapError {
        if let cstr = stoolap_tx_errmsg(tx) {
            let msg = String(cString: cstr)
            if !msg.isEmpty {
                return StoolapError(msg)
            }
        }
        return StoolapError("unknown transaction error")
    }

    /// Read the error message attached to a rows handle.
    @usableFromInline
    static func from(rows: OpaquePointer) -> StoolapError {
        if let cstr = stoolap_rows_errmsg(rows) {
            let msg = String(cString: cstr)
            if !msg.isEmpty {
                return StoolapError(msg)
            }
        }
        return StoolapError("unknown rows error")
    }
}
