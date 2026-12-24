import Foundation

/// When to ask for a donation: once, after two weeks of use, and never again once answered.
public struct DonationAsk: Codable, Equatable, Sendable {
    static let daysBefore = 14
    private var days = 0
    private var lastDay: Date?
    private var isAnswered = false

    public init() {}

    public var isDue: Bool { days >= Self.daysBefore && !isAnswered }

    /// Counts each day Otho runs, however often it is called.
    public mutating func ran(on date: Date, calendar: Calendar = .current) {
        let day = calendar.startOfDay(for: date)
        guard !isAnswered, days < Self.daysBefore, day != lastDay else { return }
        lastDay = day
        days += 1
    }

    public mutating func answer() { isAnswered = true }
}
