import Foundation

/// aib's times are "yyyy-MM-ddTHH:mm" in local time.
enum When {
    /// aib writes Gregorian years whatever calendar this Mac shows.
    private static let calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .current
        return calendar
    }()

    static func date(_ text: String?) -> Date? {
        guard let text else { return nil }
        let parts = text.split(whereSeparator: { "-T: ".contains($0) }).compactMap { Int($0) }
        guard parts.count >= 5 else { return nil }
        return calendar.date(from: DateComponents(year: parts[0], month: parts[1], day: parts[2], hour: parts[3], minute: parts[4]))
    }

    /// "방금", "12분 전", "오늘 09:42", "어제 18:20", "12-19 10:12".
    static func label(_ date: Date?, now: Date) -> String {
        guard let date else { return "시각 없음" }
        let seconds = now.timeIntervalSince(date)
        let clock = String(format: "%02d:%02d", calendar.component(.hour, from: date), calendar.component(.minute, from: date))
        if seconds >= 0, seconds < 60 { return "방금" }
        if seconds >= 0, seconds < 3600 { return "\(Int(seconds / 60))분 전" }
        let days = calendar.dateComponents([.day], from: calendar.startOfDay(for: date), to: calendar.startOfDay(for: now)).day ?? 0
        if days == 0 { return "오늘 \(clock)" }
        if days == 1 { return "어제 \(clock)" }
        return String(format: "%02d-%02d ", calendar.component(.month, from: date), calendar.component(.day, from: date)) + clock
    }

    /// "3일째", "5시간째", "12분째".
    static func span(since date: Date, now: Date) -> String {
        let seconds = max(0, now.timeIntervalSince(date))
        if seconds >= 86400 { return "\(Int(seconds / 86400))일째" }
        if seconds >= 3600 { return "\(Int(seconds / 3600))시간째" }
        return "\(max(1, Int(seconds / 60)))분째"
    }
}
