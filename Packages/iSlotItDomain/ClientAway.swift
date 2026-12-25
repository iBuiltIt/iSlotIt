import Foundation

/// A saved occurrence, including its last agreed time. A pending return occupies
/// no time. The cancellation remains in force until a destination is accepted.
public struct AwayVisit: Identifiable, Equatable, Codable, Sendable {
    public enum Status: String, Codable, Sendable {
        case skipped, restored, needsTime, declined
    }

    public let id: UUID
    public let date: String
    public let minute: Int
    public let duration: Int
    public let repeating: Bool
    public let locked: Bool
    public let sharedVisit: String?
    public package(set) var status: Status
    package var effect: UUID?

    package init(id: UUID, time: AppointmentTime, repeating: Bool, locked: Bool, sharedVisit: String?) {
        self.id = id
        date = time.civilDate
        minute = time.minuteOfDay
        duration = time.duration
        self.repeating = repeating
        self.locked = locked
        self.sharedVisit = sharedVisit
        status = .skipped
    }

    public func time(in zone: TimeZone) throws -> AppointmentTime {
        try AppointmentTime(civilDate: date, minuteOfDay: minute, zone: zone, duration: duration)
    }
}

public struct AwayPeriod: Identifiable, Codable, Equatable, Sendable {
    public let id: UUID
    public let clientID: UUID
    public let previous: UUID?
    package var otherParents: [UUID]?
    package var parents: [UUID] { [previous].compactMap { $0 } + (otherParents ?? []) }
    public let firstDate: String
    public let lastDate: String
    public let ended: Bool
    public package(set) var visits: [AwayVisit]

    package init(id: UUID, clientID: UUID, previous: UUID?, firstDate: String, lastDate: String,
                 ended: Bool, visits: [AwayVisit]) {
        self.id = id
        self.clientID = clientID
        self.previous = previous
        self.firstDate = firstDate
        self.lastDate = lastDate
        self.ended = ended
        self.visits = visits.sorted { ($0.date, $0.minute, $0.id.uuidString) < ($1.date, $1.minute, $1.id.uuidString) }
    }

    package func interval(in zone: TimeZone) throws -> Range<Date> {
        try ClientAbsenceRecord(id: id, clientID: clientID, firstDate: firstDate,
                                lastDate: lastDate, zone: zone).absence.interval
    }

    package func validate(in zone: TimeZone) throws {
        _ = try interval(in: zone)
        guard !parents.contains(id), Set(parents).count == parents.count,
              Set(visits.map(\.id)).count == visits.count else { throw ScheduleError.invalidTime }
        for visit in visits { _ = try visit.time(in: zone) }
    }

    /// Merge independent exceptions to the same set of dates. A change to
    /// both versions of one visit or competing ranges keeps both revisions.
    package func merging(_ siblings: [AwayPeriod]) -> AwayPeriod? {
        let ordered = siblings.sorted { $0.id.uuidString < $1.id.uuidString }
        guard var result = ordered.first, ordered.allSatisfy({
            $0.clientID == clientID && $0.firstDate == firstDate && $0.lastDate == lastDate && $0.ended == ended
        }) else { return nil }
        let base = Dictionary(uniqueKeysWithValues: visits.map { ($0.id, $0) })
        var merged = base
        for sibling in ordered {
            guard sibling.visits.count == visits.count else { return nil }
            for visit in sibling.visits {
                guard let original = base[visit.id] else { return nil }
                if visit == original { continue }
                guard merged[visit.id] == original || merged[visit.id] == visit else { return nil }
                merged[visit.id] = visit
            }
        }
        result.visits = visits.compactMap { merged[$0.id] }
        return result
    }

    public var pending: [AwayVisit] { visits.filter { $0.status == .needsTime } }
}

public enum AwayChange: Equatable, Sendable {
    case dates(first: String, last: String)
    case restoreAll
    case restore(UUID, at: AppointmentTime? = nil)
    case skip(UUID)
}

public enum AwayError: Error, LocalizedError {
    case overlap, changed, unavailable, conflict, confirm

    public var errorDescription: String? {
        switch self {
        case .confirm: "This client is away. Book this visit anyway?"
        case .overlap: "These dates overlap another time away. Edit that period or choose different dates."
        case .changed: "The schedule changed. Review the visits again."
        case .unavailable: "That time is unavailable. Choose another time."
        case .conflict: "Review the conflicting visit before changing these dates."
        }
    }
}
