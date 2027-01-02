import Foundation

/// Dates as feeds really write them: “EST”, a wrong or missing weekday, “Sept. 3”, two-digit years, or the ISO way.
enum FeedDate {
    static func read(_ text: String) -> Double? {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard (6...64).contains(text.utf8.count) else { return nil }
        return iso(text) ?? spoken(text)
    }

    private static let months = ["jan", "feb", "mar", "apr", "may", "jun", "jul", "aug", "sep", "oct", "nov", "dec"]
    private static let zones: [String: Double] = [
        "GMT": 0, "UT": 0, "UTC": 0, "Z": 0, "WET": 0, "EST": -5, "EDT": -4, "ET": -5, "CST": -6, "CDT": -5,
        "CT": -6, "MST": -7, "MDT": -6, "MT": -7, "PST": -8, "PDT": -7, "PT": -8, "AKST": -9, "AKDT": -8, "HST": -10,
        "BST": 1, "IST": 5.5, "WEST": 1, "CET": 1, "CEST": 2, "MEZ": 1, "MESZ": 2, "EET": 2, "EEST": 3, "MSK": 3,
        "SGT": 8, "HKT": 8, "JST": 9, "KST": 9, "AWST": 8, "ACST": 9.5, "AEST": 10, "AEDT": 11, "NZST": 12, "NZDT": 13,
    ]

    /// 2026-12-03, with or without a time, a fraction or a zone.
    private static func iso(_ text: String) -> Double? {
        let parts = text.split(maxSplits: 1, whereSeparator: { $0 == "T" || $0 == "t" || $0 == " " })
        let day = (parts.first ?? "").split(separator: "-").map { Int($0) }
        guard day.count == 3, let year = day[0], let month = day[1], let date = day[2], year > 999 else { return nil }
        guard parts.count == 2 else { return seconds(year, month, date, 0, 0) }
        var clock = String(parts[1]).trimmingCharacters(in: .whitespaces)
        var zone = 0.0
        if let mark = clock.lastIndex(where: { $0 == "+" || $0 == "-" || $0 == "Z" || $0 == "z" }) {
            zone = offset(String(clock[mark...])) ?? 0
            clock = String(clock[..<mark])
        }
        guard let time = time(clock) else { return nil }
        return seconds(year, month, date, time, zone)
    }

    /// Thu, 3 Dec 2026 17:00:00 +0000, and everything that people make of it.
    private static func spoken(_ text: String) -> Double? {
        var day: Int?
        var month: Int?
        var year: Int?
        var clock: Double?
        var zone: Double?
        for word in text.split(whereSeparator: { $0 == " " || $0 == "," || $0 == "\t" || $0 == "\n" }) {
            let piece = String(word)
            if piece.contains(":"), clock == nil {
                clock = time(piece)
            } else if let first = piece.first, first.isNumber {
                let digits = piece.prefix { $0.isNumber }
                guard let number = Int(digits) else { return nil }
                if day == nil, digits.count <= 2 {
                    day = number
                } else if year == nil {
                    year = number < 70 ? 2000 + number : number < 100 ? 1900 + number : number
                }
            } else if month == nil, let found = months.firstIndex(of: String(piece.lowercased().prefix(3))),
                piece.count > 2
            {
                month = found + 1
            } else if let hour = clock, ["AM", "PM"].contains(piece.uppercased()) {
                let twelfth = hour.truncatingRemainder(dividingBy: 43_200)
                clock = twelfth + (piece.uppercased() == "PM" ? 43_200 : 0)
            } else if clock != nil, zone == nil {
                zone = offset(piece)
            }
        }
        guard let day, let month, let year else { return nil }
        return seconds(year, month, day, clock ?? 0, zone ?? 0)
    }

    /// Seconds into the day.
    private static func time(_ text: String) -> Double? {
        let parts = text.split(separator: ":").map { Double($0.replacingOccurrences(of: ",", with: ".")) }
        guard (2...3).contains(parts.count), let hour = parts[0], let minute = parts[1], (0...24).contains(hour),
            (0..<60).contains(minute)
        else { return nil }
        let second = parts.count == 3 ? parts[2] ?? 0 : 0
        return hour * 3600 + minute * 60 + min(60, max(0, second))
    }

    /// +0100, -05:00, GMT+2 or a name.
    private static func offset(_ text: String) -> Double? {
        let text = text.uppercased().trimmingCharacters(in: CharacterSet(charactersIn: "()"))
        if let known = zones[text] { return known * 3600 }
        guard let mark = text.firstIndex(where: { $0 == "+" || $0 == "-" }) else { return nil }
        let digits = text[text.index(after: mark)...].filter(\.isNumber)
        guard let number = Double(digits) else { return nil }
        let hours = digits.count <= 2 ? number : (number / 100).rounded(.down)
        let minutes = digits.count <= 2 ? 0 : number.truncatingRemainder(dividingBy: 100)
        guard hours <= 14, minutes < 60 else { return nil }
        return (text[mark] == "-" ? -1 : 1) * (hours * 3600 + minutes * 60)
    }

    private static func seconds(_ year: Int, _ month: Int, _ day: Int, _ clock: Double, _ zone: Double) -> Double? {
        guard (1970...2200).contains(year), (1...12).contains(month), (1...31).contains(day) else { return nil }
        // Days since 1970, counting years from March so a leap day comes last.
        let y = month > 2 ? year : year - 1
        let era = y / 400
        let yoe = y - era * 400
        let doy = (153 * (month + (month > 2 ? -3 : 9)) + 2) / 5 + day - 1
        let days = era * 146_097 + yoe * 365 + yoe / 4 - yoe / 100 + doy - 719_468
        return Double(days) * 86_400 + clock - zone
    }
}

/// Small mistakes that make a whole feed unreadable, put right before a second try.
enum FeedRepair {
    /// Lone ampersands, HTML names that XML doesn’t know, control characters, and letters in another encoding.
    static func mend(_ data: Data) -> Data {
        let head = String(decoding: data.prefix(200), as: UTF8.self).lowercased()
        // Another encoding, if it says so, is read as it is.
        let unicode = !head.contains("encoding=") || head.contains("utf-8") || head.contains("utf8")
        let bytes = [UInt8](data)
        var out = [UInt8]()
        out.reserveCapacity(bytes.count + 4096)
        var n = 0
        var quoted = false
        func starts(_ mark: String, at index: Int) -> Bool {
            let mark = Array(mark.utf8)
            return index + mark.count <= bytes.count && bytes[index..<index + mark.count].elementsEqual(mark)
        }
        while n < bytes.count {
            let byte = bytes[n]
            if byte == 0x3C, !quoted, starts("<![CDATA[", at: n) { quoted = true }
            if byte == 0x5D, quoted, starts("]]>", at: n) { quoted = false }
            if byte < 0x20, byte != 0x09, byte != 0x0A, byte != 0x0D {
                n += 1
            } else if byte == 0x26, !quoted, !isEntity(bytes, at: n) {
                out.append(contentsOf: Array("&amp;".utf8))
                n += 1
            } else if byte < 0x80 || !unicode {
                out.append(byte)
                n += 1
            } else {
                let length = letter(bytes, at: n)
                if length > 0 {
                    out.append(contentsOf: bytes[n..<n + length])
                    n += length
                } else {
                    // A stray byte from the days before Unicode.
                    out.append(contentsOf: [0xC0 | byte >> 6, 0x80 | byte & 0x3F])
                    n += 1
                }
            }
        }
        return Data(out)
    }

    /// The five names XML knows, and numbers.
    private static func isEntity(_ bytes: [UInt8], at index: Int) -> Bool {
        var end = index + 1
        while end < bytes.count, end - index < 12, bytes[end] != 0x3B { end += 1 }
        guard end < bytes.count, bytes[end] == 0x3B, end > index + 1 else { return false }
        let name = String(decoding: bytes[index + 1..<end], as: UTF8.self)
        if name.hasPrefix("#x") || name.hasPrefix("#X") {
            return UInt32(name.dropFirst(2), radix: 16).map { $0 > 31 || $0 == 9 || $0 == 10 || $0 == 13 } ?? false
        }
        if name.hasPrefix("#") {
            return UInt32(name.dropFirst()).map { $0 > 31 || $0 == 9 || $0 == 10 || $0 == 13 } ?? false
        }
        return ["amp", "lt", "gt", "quot", "apos"].contains(name)
    }

    /// How many bytes one letter takes up, or 0 if it isn’t one.
    private static func letter(_ bytes: [UInt8], at index: Int) -> Int {
        let length = switch bytes[index] {
        case 0xC2...0xDF: 2
        case 0xE0...0xEF: 3
        case 0xF0...0xF4: 4
        default: 0
        }
        guard length > 0, index + length <= bytes.count,
            bytes[index + 1..<index + length].allSatisfy({ $0 & 0xC0 == 0x80 })
        else { return 0 }
        return length
    }
}
