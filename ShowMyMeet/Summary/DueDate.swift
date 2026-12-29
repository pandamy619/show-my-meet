import Foundation

/// The day meant by words like "tomorrow" or "by Wednesday", counted from the day of the meeting. Only what is certain:
/// "on the week" or "later" have no date.
enum DueDate {
    private static let weekdays = [
        "воскресен": 1, "понедельник": 2, "вторник": 3, "сред": 4, "четверг": 5, "пятниц": 6, "суббот": 7,
        "sunday": 1, "monday": 2, "tuesday": 3, "wednesday": 4, "thursday": 5, "friday": 6, "saturday": 7,
    ]
    private static let months = [
        "январ": 1, "феврал": 2, "март": 3, "апрел": 4, "мая": 5, "май": 5, "июн": 6, "июл": 7, "август": 8,
        "сентябр": 9, "октябр": 10, "ноябр": 11, "декабр": 12,
    ]
    private static let numbers = [
        "один": 1, "одну": 1, "два": 2, "две": 2, "пару": 2, "три": 3, "четыре": 4, "пять": 5, "шесть": 6, "семь": 7,
        "десять": 10,
    ]

    /// The words of a time within a longer text: "by February", "до конца недели", "к 15 января".
    static func phrase(in text: String) -> String? {
        let ends = "конца|концу|начала|началу|середины|середине|the end of|end of"
        let days =
            "понедельник|вторник|среде|среды|четверг|пятниц|суббот|воскресень|"
            + "monday|tuesday|wednesday|thursday|friday|saturday|sunday"
        let names =
            "январ|феврал|март|апрел|маю|мая|июн|июл|август|сентябр|октябр|ноябр|декабр|"
            + "january|february|march|april|may|june|july|august|september|october|november|december"
        let spans = "дня|дню|недели|месяца|года|day|week|month|year"
        let pattern =
            "(?<![\\p{L}\\d])(?:к|до|by|until)\\s+"
            + "(?:(?:\(ends))\\s+(?:\(spans)|(?:\(names))\\p{L}{0,2})|(?:\\d{1,2}\\s+)?(?:\(days)|\(names))\\p{L}{0,2})"
            + "(?!\\p{L})"
        return text.range(of: pattern, options: [.regularExpression, .caseInsensitive]).map { String(text[$0]) }
    }

    static func date(_ text: String, from day: Date, calendar: Calendar = .current) -> Date? {
        let today = calendar.startOfDay(for: day)
        let words = text.lowercased().replacingOccurrences(of: "ё", with: "е")
            .split { !$0.isLetter && !$0.isNumber }.map(String.init)
        func has(_ start: String) -> Bool { words.contains { $0.hasPrefix(start) } }
        func after(_ days: Int) -> Date? { calendar.date(byAdding: .day, value: days, to: today) }

        if has("послезавтра") { return after(2) }
        if has("завтра") || has("tomorrow") { return after(1) }
        if has("сегодня") || has("вечером") || has("today") || has("tonight") { return today }
        if let date = named(words, from: today, calendar) { return date }
        if let date = counted(words, after) { return date }
        if has("конц") || has("end") {
            return end(of: words, today, calendar)
        }
        for (name, weekday) in weekdays where has(name) {
            let ahead = (weekday - calendar.component(.weekday, from: today) + 7) % 7
            // On a Wednesday "by Wednesday" is the next one.
            return after(ahead == 0 ? 7 : ahead)
        }
        return nil
    }

    /// "12 января", "15-го", "до 15 числа": the next such day.
    private static func named(_ words: [String], from today: Date, _ calendar: Calendar) -> Date? {
        for (index, word) in words.enumerated() {
            guard let day = Int(word), (1...31).contains(day) else {
                continue
            }
            let next = index + 1 < words.count ? words[index + 1] : ""
            let month = months.first { next.hasPrefix($0.key) }?.value
            guard month != nil || next == "го" || next.hasPrefix("числ") else {
                continue
            }
            let wanted = DateComponents(month: month, day: day)
            return calendar.nextDate(
                after: today.addingTimeInterval(-1), matching: wanted, matchingPolicy: .strict)
        }
        return nil
    }

    /// "за два дня", "через неделю", "через 3 дня".
    private static func counted(_ words: [String], _ after: (Int) -> Date?) -> Date? {
        guard let start = words.firstIndex(where: { ["за", "через", "in"].contains($0) }) else {
            return nil
        }
        let rest = words[(start + 1)...].prefix(2)
        let count = rest.first.flatMap { Int($0) ?? numbers[$0] } ?? 1
        guard let unit = rest.first(where: { $0.hasPrefix("д") || $0.hasPrefix("недел") || $0.hasPrefix("day") }) else {
            return nil
        }
        // "два" begins like "дня".
        let isDay = ["день", "дня", "дней", "day", "days"].contains(unit) || rest.contains { $0.hasPrefix("дн") }
        let isWeek = rest.contains { $0.hasPrefix("недел") }
        return isWeek ? after(count * 7) : isDay ? after(count) : nil
    }

    /// "до конца недели": its last working day, or its last day when that is over.
    private static func end(of words: [String], _ today: Date, _ calendar: Calendar) -> Date? {
        func has(_ starts: String...) -> Bool { words.contains { word in starts.contains { word.hasPrefix($0) } } }
        if has("дня", "day") {
            return today
        }
        if has("недел", "week") {
            let weekday = calendar.component(.weekday, from: today)
            let ahead = weekday == 1 ? 0 : weekday == 7 ? 1 : 6 - weekday
            return calendar.date(byAdding: .day, value: ahead, to: today)
        }
        for (names, unit) in [(["месяц", "month"], Calendar.Component.month), (["год", "year"], .year)]
        where names.contains(where: { has($0) }) {
            return calendar.dateInterval(of: unit, for: today).flatMap {
                calendar.date(byAdding: .day, value: -1, to: $0.end)
            }
        }
        return nil
    }
}
