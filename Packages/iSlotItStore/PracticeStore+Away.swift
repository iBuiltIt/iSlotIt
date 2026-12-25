import Foundation
import GRDB
import iSlotItDomain

public struct AwayReview: Equatable, Sendable {
    public let period: AwayPeriod
    public let changes: [AwayVisit]
    public let conflicts: [UUID: String]
    fileprivate let action: AwayChange
    fileprivate let steps: [UUID: Step]

    fileprivate enum Step: Equatable, Sendable {
        case release(BookingState)
        case omit(StandingVisit)
        case plan(PlannedAttendeesReview, away: Bool)
        case resume(Appointment, BookingState, proposal: Bool)
        case leaveUnscheduled
    }
}

public struct AwayEditState: Equatable, Sendable {
    fileprivate let period: AwayPeriod?
    fileprivate let bookings: [UUID: BookingEditSnapshot]
    fileprivate let plans: [UUID: PlannedAttendeesReview]
}

public struct AwayEditReceipt: Sendable {
    public let clientID: UUID
    public let before: AwayEditState
    public let after: AwayEditState
}

public struct AwayReturn: Identifiable, Sendable {
    public let period: AwayPeriod
    public let visit: AwayVisit
    public let client: Client
    public var id: UUID { visit.id }
}

extension PracticeStore {
    public var awayToday: Date { now() }

    public func awayPeriods(for clientID: UUID) throws -> [AwayPeriod] {
        try db.read { db in
            let records = try ClientScheduleRecords(in: db, zone: timeZone)
            let periods = records.away.values.filter { $0.clientID == clientID }
            guard !periods.isEmpty else { return [] }
            let validation = try bookingValidation(in: db)
            return try periods.map { try expandedAway($0, validation: validation) }
                .sorted { ($0.firstDate, $0.id.uuidString) < ($1.firstDate, $1.id.uuidString) }
        }
    }

    public func awayReturns(on day: Date) throws -> [AwayReturn] {
        let date = AppointmentTime.dayKey(day, in: sessionCalendar)
        return try db.read { db in
            let records = try ClientScheduleRecords(in: db, zone: timeZone)
            var result: [AwayReturn] = []
            for period in records.away.values {
                for item in period.pending where item.date == date {
                    let client = try Self.client(withID: period.clientID, in: db)
                    result.append(AwayReturn(period: period, visit: item, client: client))
                }
            }
            return result.sorted { ($0.visit.minute, $0.client.name) < ($1.visit.minute, $1.client.name) }
        }
    }

    func requireAwayAgreement(_ clientID: UUID, at time: AppointmentTime, in db: Database) throws {
        let records = try ClientScheduleRecords(in: db, zone: timeZone)
        for period in records.away.values where period.clientID == clientID && !period.ended {
            if try period.interval(in: timeZone).overlaps(time.start..<time.end) { throw AwayError.confirm }
        }
    }

    public func previewAway(for clientID: UUID, replacing period: AwayPeriod? = nil,
                            change: AwayChange) throws -> AwayReview {
        try db.read { db in
            try awayReview(clientID, previous: period?.id, change: change, id: UUID(), in: db)
        }
    }

    // Include repeats added after the holiday was saved, without writing on a read.
    private func expandedAway(_ period: AwayPeriod, validation: BookingValidation) throws -> AwayPeriod {
        guard !period.ended else { return period }
        var expanded = period
        var known = Set(period.visits.map(\.id))
        let span = try period.interval(in: timeZone)
        for visit in awayProposals(span, validation: validation) where visit.slot.group == nil &&
            visit.slot.client.id == period.clientID && known.insert(visit.id).inserted {
            if let time = visit.time, time.start >= now() {
                expanded.visits.append(AwayVisit(id: visit.id, time: time, repeating: true, locked: false, sharedVisit: nil))
            }
        }
        expanded.visits.sort { ($0.date, $0.minute) < ($1.date, $1.minute) }
        return expanded
    }

    private func awayProposals(_ span: Range<Date>, validation: BookingValidation) -> [StandingVisit] {
        let calendar = sessionCalendar
        let start = span.lowerBound.addingTimeInterval(-86400)
        var result: [StandingVisit] = []
        for slot in validation.slots {
            var next = slot.nextOccurrence(onOrAfter: start)
            while let day = next, day < span.upperBound {
                if let visit = slot.visit(on: day), let time = visit.time,
                   visit.slot.isActive(on: visit.civilDate), validation.states[visit.id] == nil,
                   span.overlaps(time.start..<time.end),
                   !validation.absences.contains(where: { $0.soloExceptions == nil && $0.includes(visit) }) {
                    result.append(visit)
                }
                next = calendar.date(byAdding: .day, value: 1, to: day).flatMap { slot.nextOccurrence(onOrAfter: $0) }
            }
        }
        return result
    }

    private func awayReview(_ clientID: UUID, previous: UUID?, change: AwayChange, id: UUID,
                            in db: Database) throws -> AwayReview {
        let client = try Self.client(withID: clientID, in: db)
        let records = try ClientScheduleRecords(in: db, zone: timeZone)
        let validation = try bookingValidation(in: db)
        let ledger = try ledgerSnapshot(db)
        let cutoff = now()
        let old = try previous.flatMap { records.away[$0] }.map { try expandedAway($0, validation: validation) }
        guard previous == old?.id, old == nil || old?.clientID == clientID else { throw AwayError.changed }
        let first: String, last: String, ended: Bool
        if case let .dates(from, to) = change {
            first = from
            last = to
            ended = false
            guard old?.ended != true else { throw AwayError.changed }
        } else {
            guard let old else { throw AwayError.changed }
            first = old.firstDate
            last = old.lastDate
            ended = old.ended || change == .restoreAll
        }
        let span = try ClientAbsenceRecord(id: id, clientID: clientID, firstDate: first,
                                           lastDate: last, zone: timeZone).absence.interval
        var items = Dictionary(uniqueKeysWithValues: (old?.visits ?? []).map { ($0.id, $0) })
        var steps: [UUID: AwayReview.Step] = [:]
        var conflicts: [UUID: String] = [:]
        var placed: [Appointment] = []
        let plans = try PlannedAttendeeRecords.plans(in: db)
        let recurring = try recurringDropIns(in: db, bookingStates: Array(validation.states.values))
        let person = PlannedAttendeeID.client(clientID)

        func consider(_ target: PlannedAttendeesTarget, host: Client, group: GroupRoster?, time: AppointmentTime,
                      booking: BookingState?) throws {
            let key = target.id
            guard time.start >= cutoff, span.overlaps(time.start..<time.end),
                  hasUnrecordedOutcome(key, ledger: ledger) else { return }
            let saved = plans.settled[key]
            let solo = group == nil && host.id == clientID
            let included = solo || group?.members.contains { $0.id == clientID } == true ||
                saved?.dropIns.contains { $0.attendeeID == person } == true ||
                recurring[key, default: []].contains { $0.attendeeID == person && saved?.removedRecurring.contains($0.id) != true }
            guard included else { return }
            if case .dates = change {
                guard items[key] == nil else { return }
                if let old, try old.interval(in: timeZone).overlaps(time.start..<time.end) { return }
            } else {
                guard case .skip(key) = change, items[key]?.status == .restored else { return }
            }
            guard !plans.conflicts.contains(key), booking?.overlappingBookingIDs.isEmpty != false else { throw AwayError.conflict }
            if solo {
                switch target {
                case .booking:
                    guard let booking else { throw AwayError.changed }
                    steps[key] = .release(booking)
                case .proposal(let visit): steps[key] = .omit(visit)
                }
            } else {
                guard saved?.away.contains(person) != true else { return }
                let review = try plannedAttendeesReview(for: target, ledger: ledger, in: db)
                steps[key] = .plan(review, away: true)
            }
            items[key] = AwayVisit(id: key, time: time, repeating: booking == nil || booking?.heads.first?.standingSlotID != nil,
                                   locked: booking?.phase == .confirmed, sharedVisit: solo ? nil : (group?.name ?? host.name))
        }

        let scanning: Bool
        switch change {
        case .dates:
            guard span.upperBound > cutoff else { throw AwayError.changed }
            for other in records.away.values where other.id != previous && other.clientID == clientID && !other.ended {
                if try other.interval(in: timeZone).overlaps(span) { throw AwayError.overlap }
            }
            scanning = true
        case .skip(let key): scanning = items[key]?.status == .restored
        default: scanning = false
        }
        // A shortened range must still find group visits and later repeats
        // in the part being restored.
        let former = try old?.interval(in: timeZone) ?? span
        let search = min(span.lowerBound, former.lowerBound)..<max(span.upperBound, former.upperBound)
        let proposals = awayProposals(search, validation: validation)
        if scanning {
            for state in validation.states.values {
                if state.phase == .conflict, state.participantIDs.contains(clientID),
                   state.heldTimes.contains(where: { span.overlaps($0.start..<$0.end) }) { throw AwayError.conflict }
                guard let time = state.time, span.overlaps(time.start..<time.end) else { continue }
                let host = try Self.client(withID: state.clientID, in: db)
                let appointment = Appointment(id: state.id, client: host, time: time, group: state.group)
                try consider(.booking(appointment), host: host, group: state.group, time: time, booking: state)
            }
            for visit in proposals {
                guard let time = visit.time else { continue }
                try consider(.proposal(visit), host: visit.slot.client, group: visit.slot.group?.roster, time: time, booking: nil)
            }
        }
        for var item in old?.visits ?? [] where item.status != .restored {
            let key = item.id
            let original = try item.time(in: timeZone)
            var destination = original
            switch change {
            case .dates:
                guard item.status == .skipped, !span.overlaps(original.start..<original.end) else { continue }
            case .restoreAll:
                guard item.status == .skipped else { continue }
            case .restore(key, let custom):
                if let custom { destination = custom }
            case .skip(key) where item.status == .needsTime:
                item.status = .declined
                steps[key] = .leaveUnscheduled
                items[key] = item
                continue
            default: continue
            }
            if original.start < cutoff && destination == original {
                if case .restore = change { throw AwayError.unavailable }
                continue
            }
            guard destination.duration == item.duration, destination.start >= cutoff,
                  hasUnrecordedOutcome(key, ledger: ledger) else { throw AwayError.changed }
            let state = validation.states[key]
            let proposal = proposals.first { $0.id == key }
            if item.sharedVisit != nil {
                let target: PlannedAttendeesTarget
                if let state, let time = state.time {
                    target = .booking(Appointment(id: key, client: try Self.client(withID: state.clientID, in: db),
                                                  time: time, group: state.group))
                } else if let proposal { target = .proposal(proposal) }
                else { continue }
                let review = try plannedAttendeesReview(for: target, ledger: ledger, in: db)
                guard review.away.contains(person) else { continue }
                steps[key] = .plan(review, away: false)
            } else {
                if let effect = item.effect {
                    guard let state, state.clientID == clientID, state.phase == .cancelled,
                          state.headIDs == [effect] else { throw AwayError.changed }
                } else if proposal == nil { throw AwayError.changed }
                let appointment = Appointment(id: key, client: client, time: destination)
                do {
                    try validateDestination(appointment, using: validation, added: placed, in: db)
                } catch ScheduleError.overlap(let name) {
                    conflicts[key] = "Booked by \(name)"
                } catch ScheduleError.standingOverlap(let name) {
                    conflicts[key] = "Repeating visit for \(name)"
                } catch ScheduleError.trainerBlocked {
                    conflicts[key] = "Paused by a blackout"
                } catch is ScheduleError {
                    conflicts[key] = "This time is unavailable."
                } catch BookingError.unresolvedConflict {
                    conflicts[key] = "This time is held for a booking conflict."
                }
                if conflicts[key] != nil {
                    if case .restore(_, .some) = change { throw AwayError.unavailable }
                    item.status = .needsTime
                    if let proposal { steps[key] = .omit(proposal) }
                    else { steps[key] = .leaveUnscheduled }
                    items[key] = item
                    continue
                }
                if let state {
                    let sameRepeat = state.canRestoreStandingProposal && destination == original &&
                        validation.slots.contains { slot in
                            guard let visit = slot.visit(on: original.start) else { return false }
                            return visit.id == key && visit.time == original && visit.slot.client.id == clientID
                        }
                    steps[key] = .resume(appointment, state, proposal: sameRepeat)
                } else {
                    steps[key] = .leaveUnscheduled // Removing the suppression exposes the repeat.
                }
                placed.append(appointment)
            }
            item.status = .restored
            items[key] = item
        }
        if steps.isEmpty, change != .restoreAll {
            if case .dates = change {} else { throw AwayError.changed }
        }
        let changed = items.values.filter { steps[$0.id] != nil }.sorted {
            ($0.date, $0.minute, $0.id.uuidString) < ($1.date, $1.minute, $1.id.uuidString)
        }
        if case .dates = change {
            items = try items.filter { _, item in
                let time = try item.time(in: timeZone)
                return item.status == .needsTime || span.overlaps(time.start..<time.end)
            }
        }
        var period = AwayPeriod(id: id, clientID: clientID, previous: previous, firstDate: first, lastDate: last,
                                ended: ended, visits: Array(items.values))
        period.otherParents = previous.flatMap { records.mergedHeads[$0] } ?? []
        return AwayReview(period: period, changes: changed, conflicts: conflicts, action: change, steps: steps)
    }

    @discardableResult
    public func saveAway(_ review: AwayReview, recording: ((AwayEditReceipt) -> Void)? = nil) throws -> AwayPeriod {
        var receipt: AwayEditReceipt?
        let result = try db.write { db in
            var period = review.period
            if let stored = try ClientScheduleRecords.storedOperation(period.id, in: db) {
                guard case .away(let saved) = stored.change, saved.clientID == period.clientID else { throw AwayError.changed }
                return saved
            }
            guard try awayReview(period.clientID, previous: period.previous, change: review.action,
                                 id: period.id, in: db) == review else { throw AwayError.changed }
            let previous = try ClientScheduleRecords(in: db, zone: timeZone).away
            let before = try recording.map { _ in
                try awayEditState(period.previous.flatMap { previous[$0] }, steps: review.steps, in: db)
            }
            // Shortening a holiday restores visits outside the new range.
            // Those changes still need to run even though the card drops them.
            let indices = Dictionary(uniqueKeysWithValues: period.visits.indices.map { (period.visits[$0].id, $0) })
            for item in review.changes {
                guard let step = review.steps[item.id] else { continue }
                let effect: UUID?
                switch step {
                case .release(let booking):
                    effect = try cancel(booking, reason: "Away", in: db)?.id
                case .omit(let visit):
                    let appointment = Appointment(id: visit.id, client: visit.slot.client, time: try item.time(in: timeZone))
                    effect = try appendBooking(appointment, kind: .cancel, occurrence: visit, reason: "Away", in: db).id
                case .plan(let plan, let away):
                    effect = try setAway(away, clientID: period.clientID, plan: plan, in: db)
                case .resume(let appointment, let state, let proposal):
                    let saved = try appendBooking(appointment, kind: proposal ? .restoreProposal : .reinstate,
                        after: state.headIDs, inheriting: state.heads.first, in: db)
                    if item.locked, appointment.time == (try item.time(in: timeZone)) {
                        effect = try appendBooking(appointment, kind: .confirm, after: [saved.id], inheriting: saved, in: db).id
                    } else { effect = saved.id }
                case .leaveUnscheduled: continue
                }
                if let index = indices[item.id] { period.visits[index].effect = effect }
            }
            try ClientScheduleRecords.append(.away(period), clientID: period.clientID, id: period.id, in: db)
            if let before {
                receipt = try AwayEditReceipt(clientID: period.clientID, before: before,
                                               after: awayEditState(period, steps: review.steps, in: db))
            }
            return period
        }
        if let receipt { recording?(receipt) }
        return result
    }

    private func awayEditState(_ period: AwayPeriod?, steps: [UUID: AwayReview.Step], in db: Database) throws -> AwayEditState {
        var plans: [UUID: PlannedAttendeesReview] = [:]
        for (key, step) in steps {
            if case .plan(let plan, _) = step { plans[key] = try plannedAttendeesReview(for: plan.target, in: db) }
        }
        let bookings = try bookingEditSnapshots(Set(steps.keys).subtracting(plans.keys), in: db)
        return AwayEditState(period: period, bookings: bookings, plans: plans)
    }

    public func restoreAwayEdit(_ target: AwayEditState, ifCurrent expected: AwayEditState) throws -> AwayEditState {
        try db.write { db in
            let records = try ClientScheduleRecords(in: db, zone: timeZone)
            guard let current = expected.period, records.away[current.id] == current,
                  target.plans.keys == expected.plans.keys, target.bookings.keys == expected.bookings.keys,
                  try bookingEditSnapshots(Set(expected.bookings.keys), in: db) == expected.bookings
            else { throw SavedBookingEditError.changed }
            let clientID = current.clientID
            let desired = target.period
            var period = AwayPeriod(id: UUID(), clientID: clientID, previous: current.id,
                firstDate: desired?.firstDate ?? current.firstDate, lastDate: desired?.lastDate ?? current.lastDate,
                ended: desired?.ended ?? true, visits: desired?.visits ?? [])
            period.otherParents = records.mergedHeads[current.id] ?? []
            if !period.ended {
                let span = try period.interval(in: timeZone)
                for other in records.away.values where other.clientID == clientID && other.id != current.id && !other.ended {
                    if try other.interval(in: timeZone).overlaps(span) { throw AwayError.overlap }
                }
            }
            let slots = try standingSlots(in: db)
            let changed = BookingEditReceipt(before: expected.bookings, after: target.bookings)
            // Restoring a proposal also needs a free slot, even though it does not create a booking.
            for (id, snapshot) in changed.after where snapshot.state == nil {
                guard let head = changed.before[id]?.state?.heads.first,
                      let visit = slots.compactMap({ $0.visit(on: head.time.start) }).first(where: { $0.id == id }),
                      visit.time == head.time else { throw SavedBookingEditError.changed }
                try validateDestination(Appointment(id: id, client: visit.slot.client, time: head.time), in: db)
            }
            _ = try restoreBookingEdit(changed.after, ifCurrent: changed.before, slots: slots, in: db)
            var plans: [UUID: PlannedAttendeesReview] = [:]
            var effects: [UUID: UUID] = [:]
            for (id, plan) in expected.plans {
                guard try plannedAttendeesReview(for: plan.target, in: db) == plan, let original = target.plans[id]
                else { throw SavedBookingEditError.changed }
                effects[id] = try setAway(original.away.contains(.client(clientID)), clientID: clientID, plan: plan, in: db)
                plans[id] = try plannedAttendeesReview(for: plan.target, in: db)
            }
            let bookings = try bookingEditSnapshots(Set(expected.bookings.keys), in: db)
            for index in period.visits.indices {
                let id = period.visits[index].id
                if let effect = effects[id] ?? bookings[id]?.state?.heads.first?.id {
                    period.visits[index].effect = effect
                } else if bookings[id] != nil {
                    period.visits[index].effect = nil
                }
            }
            try ClientScheduleRecords.append(.away(period), clientID: clientID, id: period.id, in: db)
            return AwayEditState(period: period, bookings: bookings, plans: plans)
        }
    }
}
