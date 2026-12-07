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

@testable import Stoolap
import XCTest

/// `StoolapError.kind` and `isRetryable`, read from the engine's message.
final class ErrorKindTests: XCTestCase {
    private func expectError(
        _ kind: StoolapError.Kind,
        retryable: Bool,
        file: StaticString = #filePath,
        line: UInt = #line,
        _ body: () throws -> Void
    ) {
        do {
            try body()
            XCTFail("expected a \(kind) error", file: file, line: line)
        } catch let error as StoolapError {
            XCTAssertEqual(error.kind, kind, error.message, file: file, line: line)
            XCTAssertEqual(error.isRetryable, retryable, error.message, file: file, line: line)
        } catch {
            XCTFail("unexpected error \(error)", file: file, line: line)
        }
    }

    /// Two transactions update one row: the second fails at once with a
    /// write conflict, and the same work from a new BEGIN succeeds.
    func testWriteConflictIsRetryable() throws {
        let a = try Database.open("memory://error-kind-conflict")
        let b = try Database.open("memory://error-kind-conflict")
        try a.exec("CREATE TABLE t (id INTEGER PRIMARY KEY, v INTEGER)")
        try a.execute("INSERT INTO t VALUES (1, 0)")

        let first = try a.begin()
        try first.execute("UPDATE t SET v = 1 WHERE id = 1")
        let second = try b.begin()
        expectError(.writeConflict, retryable: true) {
            try second.execute("UPDATE t SET v = 2 WHERE id = 1")
        }
        try second.rollback()
        try first.commit()

        let retry = try b.begin()
        try retry.execute("UPDATE t SET v = 2 WHERE id = 1")
        try retry.commit()
        XCTAssertEqual(try a.queryOne("SELECT v FROM t WHERE id = 1")?[0], .integer(2))
    }

    /// A COMMIT refused because another transaction committed the same key
    /// first is a constraint error, which running again does not fix.
    func testRefusedCommitIsNotRetryable() throws {
        let a = try Database.open("memory://error-kind-commit")
        let b = try Database.open("memory://error-kind-commit")
        try a.exec("CREATE TABLE t (id INTEGER PRIMARY KEY, v INTEGER)")

        let first = try a.begin()
        let second = try b.begin()
        try first.execute("INSERT INTO t VALUES (1, 1)")
        try second.execute("INSERT INTO t VALUES (1, 2)")
        try first.commit()
        expectError(.primaryKeyConstraint, retryable: false) { try second.commit() }
        XCTAssertEqual(try a.queryOne("SELECT v FROM t WHERE id = 1")?[0], .integer(1))
    }

    /// NOT NULL is reported the same way on every write path.
    func testNotNullOnEveryWritePath() throws {
        let db = try Database.open(":memory:")
        try db.exec("CREATE TABLE t (id INTEGER PRIMARY KEY, v INTEGER NOT NULL)")
        try db.execute("INSERT INTO t VALUES (1, 1)")

        expectError(.notNullConstraint, retryable: false) { try db.execute("INSERT INTO t VALUES (2, NULL)") }
        expectError(.notNullConstraint, retryable: false) {
            try db.execute("INSERT INTO t VALUES ($1, $2)", [.integer(2), .null])
        }
        expectError(.notNullConstraint, retryable: false) { try db.execute("UPDATE t SET v = NULL WHERE id = 1") }
        expectError(.notNullConstraint, retryable: false) {
            try db.prepare("INSERT INTO t VALUES ($1, $2)").executeBatch([[.integer(2), .null]])
        }
        expectError(.notNullConstraint, retryable: false) {
            _ = try db.query("INSERT INTO t VALUES (2, NULL) RETURNING id")
        }
        let tx = try db.begin()
        expectError(.notNullConstraint, retryable: false) {
            try tx.execute("INSERT INTO t VALUES ($1, $2)", [.integer(2), .null])
        }
        try tx.rollback()
        XCTAssertEqual(try db.queryOne("SELECT COUNT(*) FROM t")?[0], .integer(1))
    }

    /// Each kind is read from the engine's message; anything else is `.other`.
    func testKindFromMessage() {
        let cases: [(String, StoolapError.Kind, Bool)] = [
            ("write conflict: row 1 of table 't' has uncommitted changes from transaction 2", .writeConflict, true),
            ("transaction aborted", .transactionAborted, true),
            ("table 't' schema changed; retry the statement", .schemaChanged, true),
            ("a truncate or drop overtook the statement's view; retry the statement", .viewOvertaken, true),
            ("table 't' is read-only: its volumes could not be written", .tableReadOnly, false),
            ("not null constraint failed for column v", .notNullConstraint, false),
            ("primary key constraint failed with 1 already exists in this table", .primaryKeyConstraint, false),
            ("unique constraint failed for index ux on column v with value 1", .uniqueConstraint, false),
            ("CHECK constraint failed for column v: v > 0", .checkConstraintViolation, false),
            ("CHECK constraint failed for table t: a < b", .tableCheckViolation, false),
            ("foreign key constraint violation: column 'p' in table 'c' references 'p(id)'", .foreignKeyViolation, false),
            ("parse error: unexpected token", .other, false),
            ("column 'x' not found", .other, false),
        ]
        for (message, kind, retryable) in cases {
            let error = StoolapError(message)
            XCTAssertEqual(error.kind, kind, message)
            XCTAssertEqual(error.isRetryable, retryable, message)
        }
        XCTAssertEqual(StoolapError.Kind.writeConflict.rawValue, "write_conflict")
    }
}
