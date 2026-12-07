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

import Foundation

/// Conversions between `Date` and the engine's TIMESTAMP, which holds a
/// time from year 0000 to 9999: nanoseconds from 1680-01-01 to 2254-01-01,
/// microseconds outside. The C API carries a TIMESTAMP as an Int64 of
/// nanoseconds since 1970, which reaches from 1677-09-21 to 2262-04-11.
@usableFromInline
enum Timestamp {
    /// A TIMESTAMP parameter: nanoseconds since 1970, or RFC 3339 text,
    /// which the engine reads as the time it names, for a time the
    /// nanoseconds cannot hold.
    @usableFromInline
    enum Parameter {
        case nanos(Int64)
        case text(String)
    }

    /// Seconds from 1970-01-01 to 2001-01-01, the reference date of `Date`.
    @usableFromInline static let referenceOffset: Int64 = 978_307_200

    /// 1680-01-01 to 2254-01-01 in seconds since 1970: a table stores
    /// digits below a microsecond only in this span.
    @usableFromInline static let nanosecondSpan: Range<Int64> = -9_151_488_000 ..< 8_962_185_600

    /// Length of the text form `YYYY-MM-DDTHH:MM:SS.ffffffZ`.
    @usableFromInline static let textLength = 27

    /// Whether `date` binds as text: it is too far from 1970 for an Int64
    /// of nanoseconds, with a second to spare for rounding.
    @inlinable
    static func needsText(_ date: Date) -> Bool {
        !(abs(date.timeIntervalSince1970) < 9_223_372_035)
    }

    /// The `Date` for `nanos` since 1970. Far from 2001 a `Date` cannot hold
    /// every nanosecond; the result stays in the second `nanos` is in.
    @inlinable
    static func date(nanos: Int64) -> Date {
        let (quotient, remainder) = nanos.quotientAndRemainder(dividingBy: 1_000_000_000)
        let seconds = remainder < 0 ? quotient - 1 : quotient
        let fraction = remainder < 0 ? remainder + 1_000_000_000 : remainder
        let base = Double(seconds - referenceOffset)
        let t = base + Double(fraction) / 1_000_000_000
        return Date(timeIntervalSinceReferenceDate: t < base + 1 ? t : (base + 1).nextDown)
    }

    /// The parameter for `date`, rounded to the microsecond outside
    /// 1680-2254, or an error before year 0000 or after 9999.
    @usableFromInline
    static func parameter(_ date: Date) throws -> Parameter {
        let t = date.timeIntervalSinceReferenceDate
        let whole = t.rounded(.down)
        // About 12,700 years each way: enough for the year check below.
        guard whole.isFinite, abs(whole) < 400_000_000_000 else { throw outOfRange(date) }
        var seconds = Int64(whole) + referenceOffset
        var nanos = Int64(((t - whole) * 1_000_000_000).rounded())
        if !nanosecondSpan.contains(seconds) {
            nanos = (nanos + 500) / 1000 * 1000
        }
        if nanos == 1_000_000_000 {
            seconds += 1
            nanos = 0
        }
        if !needsText(date) {
            return .nanos(seconds * 1_000_000_000 + nanos)
        }

        // Proleptic Gregorian date from days since 1970, as the engine
        // counts them (Foundation's Gregorian calendar is Julian before 1582).
        let days = seconds >= 0 ? seconds / 86400 : (seconds - 86399) / 86400
        let second = seconds - days * 86400
        let z = days + 719_468
        let era = (z >= 0 ? z : z - 146_096) / 146_097
        let dayOfEra = z - era * 146_097
        let yearOfEra = (dayOfEra - dayOfEra / 1460 + dayOfEra / 36524 - dayOfEra / 146_096) / 365
        let dayOfYear = dayOfEra - (365 * yearOfEra + yearOfEra / 4 - yearOfEra / 100)
        let mp = (5 * dayOfYear + 2) / 153
        let day = dayOfYear - (153 * mp + 2) / 5 + 1
        let month = mp < 10 ? mp + 3 : mp - 9
        let year = yearOfEra + era * 400 + (month <= 2 ? 1 : 0)
        guard (0 ... 9999).contains(year) else { throw outOfRange(date) }
        return .text(String(format: "%04lld-%02lld-%02lldT%02lld:%02lld:%02lld.%06lldZ",
                            year, month, day, second / 3600, second % 3600 / 60, second % 60, nanos / 1000))
    }

    static func outOfRange(_ date: Date) -> StoolapError {
        StoolapError("timestamp \(date) is outside years 0000 to 9999, which a TIMESTAMP can store")
    }
}
