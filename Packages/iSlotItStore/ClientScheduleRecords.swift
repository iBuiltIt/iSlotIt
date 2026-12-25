import Foundation
import GRDB
import iSlotItDomain

struct ClientScheduleRecords {
    enum Change: Codable, Equatable {
        case away(AwayPeriod)
        case addAbsence(firstDate: String, lastDate: String)
        case addPartialDayAbsence(civilDate: String, localMinutes: Range<Int>)
        case withdrawAbsence(UUID)
        case setAvailability(weekday: Int, window: Range<Int>, preference: Range<Int>?)
    }

    struct Operation: Equatable {
        let clientID: UUID
        let change: Change
    }

    private(set) var away: [UUID: AwayPeriod] = [:]
    private(set) var mergedHeads: [UUID: [UUID]] = [:]
    private(set) var scheduleAbsences: [ClientAbsence] = []
    private(set) var absences: [UUID: ClientAbsenceRecord] = [:]
    private(set) var availability: [UUID: [Int: WeeklyAvailability]] = [:]

    static func migrate(_ db: Database) throws {
        try db.execute(sql: """
            CREATE TABLE client_schedule_op (
                sequence INTEGER PRIMARY KEY,
                id TEXT NOT NULL UNIQUE,
                client_id TEXT NOT NULL REFERENCES client_revision(client_id),
                payload BLOB NOT NULL
            );
            CREATE TABLE client_schedule_outbox (
                op_id TEXT PRIMARY KEY NOT NULL REFERENCES client_schedule_op(id)
            );
            """)
    }

    init(in db: Database, zone: TimeZone) throws {
        var superseded = Set<UUID>()
        let decoder = JSONDecoder()
        let rows = try Row.fetchCursor(db, sql: "SELECT id, client_id, payload FROM client_schedule_op ORDER BY sequence")
        while let row = try rows.next() {
            let id: UUID = row["id"]
            let clientID: UUID = row["client_id"]
            let change = try decoder.decode(Change.self, from: row["payload"])
            switch change {
            case .away(let period):
                guard period.clientID == clientID, period.id == id else { throw AwayError.changed }
                try period.validate(in: zone)
                superseded.formUnion(period.parents)
                away[id] = period
            case .addAbsence(let firstDate, let lastDate):
                absences[id] = try ClientAbsenceRecord(
                    id: id, clientID: clientID, firstDate: firstDate, lastDate: lastDate, zone: zone
                )
            case .addPartialDayAbsence(let civilDate, let localMinutes):
                absences[id] = try ClientAbsenceRecord(
                    id: id, clientID: clientID, civilDate: civilDate, localMinutes: localMinutes, zone: zone
                )
            case .withdrawAbsence(let absenceID):
                absences.removeValue(forKey: absenceID)
            case .setAvailability:
                break
            }
        }
        let tips = away.values.filter { !superseded.contains($0.id) }
        for (parent, siblings) in Dictionary(grouping: tips, by: \.previous) where siblings.count > 1 {
            guard let parent, let combined = away[parent]?.merging(siblings) else { continue }
            let others = siblings.map(\.id).filter { $0 != combined.id }.sorted { $0.uuidString < $1.uuidString }
            mergedHeads[combined.id] = others
            superseded.formUnion(others)
            away[combined.id] = combined
        }
        for id in superseded { away.removeValue(forKey: id) }
        scheduleAbsences = absences.values.map(\.absence)
        for period in away.values where !period.ended {
            let exceptions = Set(period.visits.filter { $0.status == .restored }.map(\.id))
            scheduleAbsences.append(ClientAbsence(clientID: period.clientID, interval: try period.interval(in: zone),
                                                  soloExceptions: exceptions))
        }
        let weekly = try PracticeWeeklyScheduleSyncHistory(in: db, includesHours: false)
        for subject in weekly.subjects {
            guard case .clientAvailability(let clientID, let weekday) = subject,
                  let value = try weekly.availability(for: subject) else { continue }
            availability[clientID, default: [:]][weekday] = value
        }
    }

    static func append(_ change: Change, clientID: UUID, id: UUID = UUID(), in db: Database) throws {
        if try storedOperation(id, in: db) == Operation(clientID: clientID, change: change) { return }
        let enrollment = try PracticeWeeklyScheduleSyncOutbox.prepareAvailability(change, clientID: clientID, in: db)
        let absenceEnrollment = try PracticeClientAbsenceSync.prepare(change, clientID: clientID, in: db)
        try insert(change, clientID: clientID, id: id, in: db)
        try db.execute(sql: "INSERT INTO client_schedule_outbox (op_id) VALUES (?)", arguments: [id])
        try enrollment?.enroll(id, in: db)
        try absenceEnrollment?.enroll(id, in: db)
    }

    static func storedOperation(_ id: UUID, in db: Database) throws -> Operation? {
        try Row.fetchOne(db, sql: "SELECT client_id, payload FROM client_schedule_op WHERE id = ?", arguments: [id]).map {
            let clientID: UUID = try $0.decode(forColumn: "client_id")
            let payload: Data = try $0.decode(forColumn: "payload")
            return try Operation(clientID: clientID, change: JSONDecoder().decode(Change.self, from: payload))
        }
    }

    static func insert(_ change: Change, clientID: UUID, id: UUID, in db: Database) throws {
        try db.execute(sql: "INSERT INTO client_schedule_op (id, client_id, payload) VALUES (?, ?, ?)",
                       arguments: [id, clientID, try JSONEncoder().encode(change)])
    }
}
