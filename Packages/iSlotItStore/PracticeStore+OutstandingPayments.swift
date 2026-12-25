import Foundation
import GRDB
import iSlotItDomain

/// The receipt is already saved. Keep the exact visits the owner was offered,
/// so a second device cannot silently redirect the payment to a different visit.
public struct OutstandingPayments: Equatable, Sendable {
    fileprivate struct Target: Equatable, Sendable {
        let revision: VisitPaymentLine.Revision
        let lineID: VisitPaymentLine.ID
    }

    fileprivate let receipt: GroupPurchaseRecord
    fileprivate let targets: [Target]
    public let name: String
    public let available: Int
    public var package: GroupPackage { receipt.purchase.package }
    public var unpaid: Int { targets.count }
    public var applying: Int { min(unpaid, available) }
}

extension PracticeStore {
    public func outstandingPayments(after purchaseID: UUID) throws -> OutstandingPayments? {
        try db.read { try outstandingPayments(after: purchaseID, snapshot: ledgerSnapshot($0), in: $0) }
    }

    private func outstandingPayments(after purchaseID: UUID, snapshot: LedgerSnapshot, in db: Database) throws
        -> OutstandingPayments? {
        guard let buyer = snapshot.byID[purchaseID]?.clientID,
              let purchases = snapshot.soloPurchases[buyer],
              let receipt = purchases.first(where: { $0.id == purchaseID }),
              !receipt.needsReview, snapshot.remainingSoloSessions(in: receipt) > 0 else { return nil }
        let package = receipt.purchase.package
        let available = purchases.filter { $0.purchase.package == package && !$0.needsReview }
            .reduce(0) { $0 + snapshot.remainingSoloSessions(in: $1) }
        let bookings = try bookingStates(in: db)
        var targets: [OutstandingPayments.Target] = []
        // currentBookings is ordered by start time, then appointment ID. A
        // separately paying attendee need not be a member of the booked group.
        for visit in try Self.currentBookings(db, states: bookings) {
            let group = snapshot.groupAttendance.reviews[visit.id]?.decision
            let soloDue = visit.client.id == buyer && snapshot.outcomes[visit.id]?.decision?.packagePayment == .needsPayment
            let hostDue = group?.needsPayment == true && (group?.payerID == nil || group?.payerID == buyer)
            guard soloDue || hostDue || group?.attendeePayments[buyer] == .needsPayment else { continue }
            do {
                let lines = try reviewVisitPayment(for: visit, snapshot: snapshot, bookings: bookings, in: db)
                guard let line = lines.first(where: {
                    $0.account == .personal(buyer) && $0.status == .needsPayment &&
                    $0.available == package && $0.settlement != nil
                }), let revision = line.revision else { continue }
                targets.append(.init(revision: revision, lineID: line.id))
            } catch AttendanceError.outcomeNeedsReview, AttendanceError.appointmentNotEligible,
                    AttendanceError.attendeesNeedReview, is PracticeRevisionConflict {
                continue
            }
        }
        guard !targets.isEmpty else { return nil }
        return try OutstandingPayments(receipt: receipt, targets: targets, name: Self.client(withID: buyer, in: db).name,
                                       available: available)
    }

    public func applyOutstandingPayments(_ preview: OutstandingPayments, binding: PracticeSyncBinding? = nil) throws {
        try db.write { db in
            if let binding {
                try PracticeBookingSync.requireActiveBinding(binding, in: db)
                guard try PracticeBookingSyncEngineState.replayBlockReason(for: binding, in: db) == nil
                else { throw PracticeSyncError.headChanged }
            }
            guard try outstandingPayments(after: preview.receipt.id, snapshot: ledgerSnapshot(db), in: db) == preview
            else { throw AttendanceError.outcomeChanged }
            for target in preview.targets.prefix(preview.applying) {
                // Re-evaluate funding after each debit, including crossing from
                // an older receipt to the new one. Never reuse a stale preview.
                let lines = try reviewVisitPayment(for: target.revision.appointment, snapshot: ledgerSnapshot(db), in: db)
                guard let line = lines.first(where: { $0.id == target.lineID }),
                      line.revision == target.revision, line.status == .needsPayment,
                      line.available == preview.package, let settlement = line.settlement
                else { throw AttendanceError.outcomeChanged }
                switch settlement {
                case .solo(let correction):
                    try applyAttendanceCorrection(appointmentID: correction.appointmentID,
                        expectedHeads: correction.outcomeHeads, replacement: correction.replacement,
                        note: "Applied prepaid session", expectedBookingHeads: correction.bookingHeads,
                        expectedImpact: correction.impact, in: db)
                case .shared(let session, let payment):
                    guard case .recorded = try applyGroupAttendance(payment, in: session, id: UUID(), in: db)
                    else { throw AttendanceError.outcomeChanged }
                case .overage:
                    throw AttendanceError.outcomeChanged
                }
            }
        }
    }
}
