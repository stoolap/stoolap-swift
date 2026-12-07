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

/// TIMESTAMP from year 0000 to 9999 through the driver.
final class TimestampRangeTests: XCTestCase {
    private func every(_ db: Database, _ sql: String, _ params: [Value] = []) throws -> [Value] {
        let cursor = try db.queryCursor(sql, params)
        XCTAssertTrue(try cursor.next())
        return [
            try db.query(sql, params)[0][0],
            try db.queryOne(sql, params)![0],
            try db.queryRaw(sql, params)[row: 0][0],
            try cursor.value(at: 0),
        ]
    }

    /// A time just before a whole second stays in its second when read,
    /// although a Date cannot hold every nanosecond that far from 2001.
    /// (Seconds are counted from 2001, as a Date holds them: adding the
    /// 1970 offset rounds again.)
    func testReadDoesNotRoundIntoNextSecond() throws {
        let db = try Database.open(":memory:")
        try db.exec("CREATE TABLE ts (id INTEGER PRIMARY KEY, at TIMESTAMP)")
        try db.exec("""
            INSERT INTO ts VALUES
              (1, '2253-12-31 23:59:59.999999999'),
              (2, '1679-12-31 23:59:59.999999'),
              (3, '1969-12-31 23:59:59.999999999')
            """)
        let expected: [Int64: (second: Double, year: Int)] = [
            1: (7_983_878_399, 2253), 2: (-10_129_795_201, 1679), 3: (-978_307_201, 1969),
        ]
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        for (id, (second, year)) in expected {
            for value in try every(db, "SELECT at FROM ts WHERE id = \(id)") {
                let date = try XCTUnwrap(value.dateValue, "\(value)")
                XCTAssertGreaterThanOrEqual(date.timeIntervalSinceReferenceDate, second, "id \(id)")
                XCTAssertLessThan(date.timeIntervalSinceReferenceDate, second + 1, "id \(id)")
                let parts = calendar.dateComponents([.year, .month, .day, .second], from: date)
                XCTAssertEqual([parts.year, parts.month, parts.day, parts.second], [year, 12, 31, 59], "id \(id)")
            }
        }
    }

    /// A Date outside 1677-09-21 to 2262-04-11 binds as its RFC 3339 text,
    /// which a TIMESTAMP column stores and compares as a time. The engine
    /// sends such a time back as text.
    func testFarDateIsStored() throws {
        let db = try Database.open(":memory:")
        try db.exec("CREATE TABLE ts (id INTEGER PRIMARY KEY, at TIMESTAMP)")
        let cases: [(Date, String)] = [
            (Date(timeIntervalSince1970: -62_167_219_200), "0000-01-01T00:00:00+00:00"),
            (.distantPast, "0000-12-30T00:00:00+00:00"),
            (Date(timeIntervalSince1970: -62_132_730_894.5), "0001-02-03T04:05:05.500+00:00"),
            (Date(timeIntervalSince1970: -16_302_088_800), "1453-05-29T10:00:00+00:00"),
            (Date(timeIntervalSince1970: 1.1e10), "2318-07-30T19:33:20+00:00"),
            (.distantFuture, "4001-01-01T00:00:00+00:00"),
            (Date(timeIntervalSince1970: 253_402_300_799), "9999-12-31T23:59:59+00:00"),
        ]
        let insert = try db.prepare("INSERT INTO ts VALUES ($1, $2)")
        for (i, (date, _)) in cases.enumerated() {
            if i % 2 == 0 {
                try db.execute("INSERT INTO ts VALUES ($1, $2)", [.integer(Int64(i)), .timestamp(date)])
            } else {
                try insert.executeBatch([[.integer(Int64(i)), .timestamp(date)]])
            }
        }
        let rows = try db.query("SELECT id, at FROM ts ORDER BY at")
        XCTAssertEqual(rows.map { $0[0] }, (0 ..< cases.count).map { .integer(Int64($0)) })
        XCTAssertEqual(rows.map { $0[1] }, cases.map { .text($0.1) })

        let before1000 = try db.query("SELECT id FROM ts WHERE at < $1 ORDER BY id",
                                      [.timestamp(Date(timeIntervalSince1970: -30_610_224_000))])
        XCTAssertEqual(before1000.map { $0[0] }, [.integer(0), .integer(1), .integer(2)])
        XCTAssertEqual(try db.queryOne("SELECT id FROM ts WHERE at = $1", [.timestamp(.distantFuture)])?[0],
                       .integer(5))
    }

    /// Outside 1680 to 2254 a table stores whole microseconds, so the
    /// digits a Date carries below one are rounded away.
    func testDateNearNanosecondRangeEndsIsStored() throws {
        let db = try Database.open(":memory:")
        try db.exec("CREATE TABLE ts (id INTEGER PRIMARY KEY, at TIMESTAMP)")
        let dates = [Date(timeIntervalSince1970: 9_000_000_000.123_456_7),
                     Date(timeIntervalSince1970: -9_200_000_000.654_321_3)]
        for (i, date) in dates.enumerated() {
            try db.execute("INSERT INTO ts VALUES ($1, $2)", [.integer(Int64(i)), .timestamp(date)])
            let back = try XCTUnwrap(db.queryOne("SELECT at FROM ts WHERE id = $1", [.integer(Int64(i))])?[0].dateValue)
            XCTAssertEqual(back.timeIntervalSince1970, date.timeIntervalSince1970, accuracy: 1e-6)
        }
    }
}
