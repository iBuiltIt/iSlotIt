import Foundation
import GRDB
import iSlotItDomain
@testable import iSlotItStore
import Testing

@Suite struct AwayTests {
    @Test func twoWeeksReleaseLockedMovedAndOneOffVisitsThenRestoreIndividuallyAndInBulk() throws {
        let f = VacancyPractice()
        let store = try f.open()
        let slots = try f.seed(in: store)
        let client = slots.vacant.client.id
        let locked = try store.bookStandingVisit(slotID: slots.vacant.id, on: slots.vacant.firstTime.start)
        try store.confirm(appointmentID: locked.id)
        let one = try store.book(clientID: client, at: f.time("2026-11-27", at: 900))
        let moved = try store.bookStandingVisit(slotID: slots.vacant.id, on: f.time(f.dates[2], at: 720).start)
        let newTime = try f.time("2026-11-26", at: 840)
        try store.move(appointmentID: moved.id, to: newTime)
        let review = try store.previewAway(for: client, change: .dates(first: f.dates[0], last: "2026-12-08"))
        #expect(review.changes.count == 4)
        #expect(try store.appointments().count == 3)
        let away = try store.saveAway(review)
        #expect(try store.saveAway(review) == away)
        #expect(try store.appointments().isEmpty)
        #expect(try store.sessionAttentionSummary().clientIDs.isEmpty)
        let reopened = try f.open()
        #expect(try reopened.awayPeriods(for: client) == [away])
        let single = try reopened.saveAway(reopened.previewAway(for: client, replacing: away, change: .restore(locked.id)))
        #expect(try reopened.bookingStates().first(where: { $0.id == locked.id })?.phase == .confirmed)
        let skipped = try reopened.saveAway(reopened.previewAway(for: client, replacing: single, change: .skip(locked.id)))
        #expect(try reopened.appointments().isEmpty)
        let taken = try reopened.book(clientID: slots.moving.client.id, at: one.time)
        let repeatDay = try f.time(f.dates[1], at: 720)
        let other = try reopened.addStandingSlot(clientID: slots.moving.client.id, startingAt: repeatDay)
        let returned = try reopened.saveAway(reopened.previewAway(for: client, replacing: skipped, change: .restoreAll))
        #expect(returned.pending.count == 2)
        #expect(try reopened.sessionAttentionSummary().clientIDs.contains(client))
        #expect(try reopened.projectedStandingVisits(on: repeatDay.start).contains { $0.slot.id == other.id })
        #expect(try reopened.awayReturns(on: one.time.start).map(\.id) == [one.id])
        #expect(try Set(reopened.appointments().map(\.id)) == [locked.id, moved.id, taken.id])
        #expect(try reopened.appointments().first(where: { $0.id == moved.id })?.time == newTime)
        #expect(throws: AwayError.unavailable) {
            try reopened.previewAway(for: client, replacing: returned, change: .restore(one.id, at: one.time))
        }
        let target = try f.time(one.time.civilDate, at: 600)
        let fixed = try reopened.saveAway(reopened.previewAway(for: client, replacing: returned, change: .restore(one.id, at: target)))
        #expect(try reopened.appointments().first(where: { $0.id == one.id })?.time == target)
        let last = try #require(fixed.pending.first)
        try reopened.saveAway(reopened.previewAway(for: client, replacing: fixed, change: .skip(last.id)))
        let rows = try reopened.sessionVisits(for: client, projecting: [repeatDay.start])
        #expect(rows.allSatisfy { $0.attentionIssues(at: reopened.awayToday).isEmpty })
        // The two standing schedules still clash after the holiday. Keep that separate warning.
        #expect(try reopened.sessionAttentionSummary().clientIDs.contains(client))
        #expect(try reopened.ledgerHistory().isEmpty)
    }

    @Test func editsKeepIndependentSkipsAndRestoreOnlyReleasedProposals() throws {
        let f = VacancyPractice()
        let store = try f.open()
        let slot = try f.seed(in: store).vacant
        let day = try f.time(f.dates[1], at: 720).start
        try store.cancelStandingVisit(slotID: slot.id, on: day, reason: "Other plans")
        let one = try store.book(clientID: slot.client.id, at: f.time(f.dates[0], at: 600))
        let away = try store.saveAway(store.previewAway(for: slot.client.id, change: .dates(first: f.dates[0], last: f.dates[2])))
        #expect(away.visits.count == 3)
        #expect(try store.appointments().isEmpty)
        let shortened = try store.saveAway(store.previewAway(for: slot.client.id, replacing: away,
            change: .dates(first: f.dates[1], last: f.dates[2])))
        #expect(shortened.visits.count == 1)
        #expect(try store.appointments() == [one])
        #expect(try store.projectedStandingVisits(on: slot.firstTime.start).contains { $0.slot.id == slot.id })
        let path = f.directory.appending(path: "Away.json")
        _ = try store.exportBackup(to: path)
        let second = VacancyPractice()
        let restored = try second.open()
        try restored.restoreBackup(restored.previewRestore(from: path))
        #expect(try restored.awayPeriods(for: slot.client.id) == [shortened])
        try restored.saveAway(restored.previewAway(for: slot.client.id, replacing: shortened, change: .restoreAll))
        #expect(try restored.projectedStandingVisits(on: day).allSatisfy { $0.slot.id != slot.id })
        #expect(try restored.appointments() == [one])
    }

    @Test func staleAndInterruptedChangesAreAtomic() throws {
        let f = VacancyPractice()
        let store = try f.open()
        let slot = try f.seed(in: store).vacant
        let action = AwayChange.dates(first: f.dates[0], last: f.dates[2])
        let stale = try store.previewAway(for: slot.client.id, change: action)
        let visit = try store.bookStandingVisit(slotID: slot.id, on: slot.firstTime.start)
        #expect(throws: AwayError.changed) { try store.saveAway(stale) }
        let current = try store.previewAway(for: slot.client.id, change: action)
        try store.db.write { try $0.execute(sql: """
            CREATE TRIGGER interrupt_away BEFORE INSERT ON client_schedule_outbox
            BEGIN SELECT RAISE(ABORT, 'interrupted'); END
            """) }
        #expect(throws: DatabaseError.self) { try store.saveAway(current) }
        #expect(try store.appointments() == [visit])
        #expect(try store.bookingStates().count == 1)
        try store.db.write { try $0.execute(sql: "DROP TRIGGER interrupt_away") }
        let away = try store.saveAway(current)
        let restore = try store.previewAway(for: slot.client.id, replacing: away, change: .restoreAll)
        let other = try store.addClient(name: "Fake other")
        try store.book(clientID: other.id, at: visit.time)
        #expect(throws: AwayError.changed) { try store.saveAway(restore) }
        #expect(try store.awayPeriods(for: slot.client.id) == [away])
    }

    @Test func shortenedRangeKeepsBlockedReturnUntilTheUserDecides() throws {
        let f = VacancyPractice()
        let store = try f.open()
        let slots = try f.seed(in: store)
        let client = slots.vacant.client.id
        let visit = try store.book(clientID: client, at: f.time(f.dates[0], at: 600))
        let away = try store.saveAway(store.previewAway(for: client, change: .dates(first: f.dates[0], last: f.dates[2])))
        let other = try store.book(clientID: slots.moving.client.id, at: visit.time)
        let shorter = try store.saveAway(store.previewAway(for: client, replacing: away,
            change: .dates(first: f.dates[1], last: f.dates[2])))
        #expect(shorter.pending.map(\.id) == [visit.id])
        let row = try #require(try store.sessionVisits(for: client, projecting: []).first { $0.id == visit.id })
        #expect(row.attentionIssues(at: visit.time.end).contains { $0.kind == .needsNewTime })
        let skipped = try store.saveAway(store.previewAway(for: client, replacing: shorter, change: .skip(visit.id)))
        #expect(skipped.pending.isEmpty)
        try store.saveAway(store.previewAway(for: client, replacing: skipped, change: .restoreAll))
        #expect(try store.awayReturns(on: visit.time.start).isEmpty)
        #expect(try store.appointments() == [other])
    }
}

extension AwayTests {
    @Test func undoAndRedoKeepTheLockAndRejectAReusedTime() throws {
        let f = VacancyPractice()
        let store = try f.open()
        let slots = try f.seed(in: store)
        let slot = slots.vacant
        let locked = try store.bookStandingVisit(slotID: slot.id, on: slot.firstTime.start)
        try store.confirm(appointmentID: locked.id)
        let review = try store.previewAway(for: slot.client.id, change: .dates(first: f.dates[0], last: f.dates[1]))
        var receipt: AwayEditReceipt?
        try store.saveAway(review) { receipt = $0 }
        let edit = try #require(receipt)
        let undone = try store.restoreAwayEdit(edit.before, ifCurrent: edit.after)
        #expect(try store.bookingStates().first(where: { $0.id == locked.id })?.phase == .confirmed)
        let redone = try store.restoreAwayEdit(edit.after, ifCurrent: undone)
        #expect(try store.appointments().isEmpty)
        let taken = try store.book(clientID: slots.moving.client.id, at: f.time(f.dates[1], at: 720))
        #expect(throws: ScheduleError.overlap(client: slots.moving.client.name)) {
            try store.restoreAwayEdit(undone, ifCurrent: redone)
        }
        #expect(try store.appointments() == [taken])
        let active = try #require(try store.awayPeriods(for: slot.client.id).first)
        let restore = try store.previewAway(for: slot.client.id, replacing: active, change: .restoreAll)
        #expect(restore.period.pending.count == 1)
    }

    @Test func bookingDuringHolidayNeedsAgreementAndOnlyExemptsThatVisit() throws {
        let f = VacancyPractice()
        let store = try f.open()
        let client = try store.addClient(name: "Sam Example")
        let time = try f.time(f.dates[0], at: 720)
        try store.saveAway(store.previewAway(for: client.id, change: .dates(first: f.dates[0], last: f.dates[2])))
        #expect(throws: AwayError.confirm) { try store.book(clientID: client.id, at: time) }
        #expect(throws: AwayError.confirm) { try store.bookRepeatingAppointment(clientID: client.id, startingAt: time) }
        let saved = try store.bookRepeatingAppointment(clientID: client.id, startingAt: time, duringTimeAway: true)
        #expect(try store.appointments() == [saved.firstVisit])
        let second = try f.time(f.dates[1], at: 720)
        #expect(try store.projectedStandingVisits(on: second.start).isEmpty)
        #expect(try store.previewStandingBookings(intersectingDay: second.start).isEmpty)
        let period = try #require(try store.awayPeriods(for: client.id).first)
        #expect(period.visits.count == 2)
        let item = try #require(period.visits.first)
        try store.saveAway(store.previewAway(for: client.id, replacing: period, change: .restore(item.id)))
        #expect(try store.projectedStandingVisits(on: second.start).map(\.id) == [item.id])
        #expect(try store.appointments() == [saved.firstVisit])
    }
}
