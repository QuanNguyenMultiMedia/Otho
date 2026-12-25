import Foundation

/// When to ask for a donation: once, after two weeks of use, and never again once answered.
public struct DonationAsk: Codable, Equatable, Sendable {
    static let daysBefore = 14
    private var days = 0
    private var lastDay: Date?
    private var isAnswered = false
    /// Optional, as older versions didn't save them.
    private var left: Int?
    private var total: Int?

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

    /// The amount someone went to pay, until they say how it went.
    public var unsure: Int? { left }
    /// Everything they said they paid.
    public var given: Int { total ?? 0 }

    public mutating func leave(for amount: Int) { answer(); left = amount }
    public mutating func confirm() { total = given + (left ?? 0); left = nil }
    public mutating func forget() { left = nil }
}
