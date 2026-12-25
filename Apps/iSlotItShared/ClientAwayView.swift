import SwiftUI
import iSlotItDomain
import iSlotItStore

private struct AwayText {
    let zone: TimeZone
    var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = zone
        return calendar
    }

    func day(_ key: String) -> Date? {
        try? AppointmentTime(civilDate: key, minuteOfDay: 720, zone: zone, duration: 1).start
    }

    func dates(_ period: AwayPeriod) -> String {
        guard let first = day(period.firstDate), let last = day(period.lastDate) else { return period.firstDate }
        let format = DateIntervalFormatter()
        format.timeZone = zone
        format.dateStyle = .medium
        format.timeStyle = .none
        return format.string(from: first, to: last)
    }

    func label(_ visit: AwayVisit) -> String {
        guard let start = try? visit.time(in: zone).start else { return visit.date }
        return label(start, minutes: visit.duration)
    }

    func label(_ start: Date, minutes: Int) -> String {
        let format = DateFormatter()
        format.timeZone = zone
        format.setLocalizedDateFormatFromTemplate("EEE MMM d y jm")
        return "\(format.string(from: start)) · \(minutes) min"
    }
}

private struct AwayRequest: Identifiable {
    enum Mode { case dates, all, restore(AwayVisit), skip(AwayVisit), schedule(AwayVisit) }
    let id = UUID()
    let period: AwayPeriod?
    let mode: Mode
}

struct ClientAwayView: View {
    let store: PracticeStore
    let reader: PracticeReader
    let client: Client
    let openDay: (UUID, Date) -> Void
    let revision: Int
    let record: (AwayEditReceipt) -> Void
    let didSave: () -> Void
    @State private var periods: [AwayPeriod] = []
    @State private var request: AwayRequest?
    @State private var expanded: Set<UUID> = []
    @State private var copied: UUID?
    @State private var failed = false
    @State private var reload = 0

    private var text: AwayText { AwayText(zone: store.timeZone) }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Button("Mark Away…", systemImage: "suitcase") { request = .init(period: nil, mode: .dates) }
                .accessibilityIdentifier("away.new")
            if failed {
                Button("Couldn’t load time away. Try Again") { reload += 1 }
            }
            ForEach(periods) { period in
                DisclosureGroup(isExpanded: Binding(get: { expanded.contains(period.id) }, set: {
                    if $0 { expanded.insert(period.id) } else { expanded.remove(period.id) }
                })) {
                    details(period)
                } label: {
                    VStack(alignment: .leading, spacing: 3) {
                        Text("\(period.ended ? "Return" : "Away") · \(text.dates(period))").fontWeight(.medium)
                        let count = period.visits.count { $0.status == .skipped || $0.status == .declined }
                        if !period.pending.isEmpty {
                            Label(period.pending.count == 1 ? "1 visit needs a new time" : "\(period.pending.count) visits need a new time", systemImage: "exclamationmark.circle")
                                .foregroundStyle(.orange)
                        } else {
                            Text(count == 1 ? "1 visit skipped" : "\(count) visits skipped").foregroundStyle(.secondary)
                        }
                    }
                }
            }
        }
        .buttonStyle(.borderless)
        .task(id: [revision, reload]) {
            do {
                let id = client.id
                let saved = try await reader.read { try $0.awayPeriods(for: id) }
                try Task.checkCancellation()
                let today = AppointmentTime.dayKey(store.awayToday, in: text.calendar)
                periods = saved.filter { (!$0.ended && $0.lastDate >= today) || !$0.pending.isEmpty }
                failed = false
            } catch { if !Task.isCancelled { failed = true } }
        }
        .sheet(item: $request) { selection in
            AwayEditor(store: store, client: client, request: selection, record: record) { saved in
                expanded.insert(saved.id)
                copied = nil
                reload += 1
                didSave()
            }
        }
    }

    @ViewBuilder
    private func details(_ period: AwayPeriod) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            ForEach(period.visits.filter { !period.ended || $0.status == .needsTime }) { visit in
                Divider()
                VStack(alignment: .leading, spacing: 4) {
                    Text(text.label(visit))
                    if let shared = visit.sharedVisit { Text(shared).font(.callout).foregroundStyle(.secondary) }
                    HStack {
                        switch visit.status {
                        case .skipped, .declined:
                            if visit.locked { Image(systemName: "lock.fill").accessibilityLabel("Previously locked") }
                            if (try? visit.time(in: store.timeZone).start) ?? .distantPast >= store.awayToday {
                                Button("Restore") { request = .init(period: period, mode: .restore(visit)) }
                                    .accessibilityIdentifier("away.restore")
                            } else { Text("Skipped").foregroundStyle(.secondary) }
                        case .restored:
                            Text("Restored").foregroundStyle(.secondary)
                            Button("Skip Again…") { request = .init(period: period, mode: .skip(visit)) }
                        case .needsTime:
                            if let date = text.day(visit.date) {
                                Button("Open Day") { openDay(visit.id, date) }
                            }
                            Button("Choose Time…") { request = .init(period: period, mode: .schedule(visit)) }
                            Button("Skip…") { request = .init(period: period, mode: .skip(visit)) }
                        }
                    }
                }
            }
            if !period.ended {
                Divider()
                let skipped = period.visits.filter { $0.status == .skipped || $0.status == .declined }
                if !skipped.isEmpty {
                    Button(copied == period.id ? "List Copied" : "Copy List", systemImage: "doc.on.doc") {
                        let list = skipped.map { text.label($0) }.joined(separator: "\n")
                        #if os(macOS)
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(list, forType: .string)
                        #else
                        UIPasteboard.general.string = list
                        #endif
                        copied = period.id
                    }
                }
                Button("Edit Dates…") { request = .init(period: period, mode: .dates) }
                Button("Restore All…") { request = .init(period: period, mode: .all) }
                    .accessibilityIdentifier("away.all")
            }
        }
        .padding(.vertical, 6)
    }
}

struct AwayDayReturns: View {
    let store: PracticeStore
    let rows: [AwayReturn]
    let record: (AwayEditReceipt) -> Void
    let didSave: () -> Void
    @State private var selection: AwayRequest?
    @State private var client: Client?

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Needs a new time").font(.headline)
            ForEach(rows) { row in
                VStack(alignment: .leading, spacing: 4) {
                    Text(row.client.name).fontWeight(.medium)
                    Text("Previously \(AwayText(zone: store.timeZone).label(row.visit))").foregroundStyle(.secondary)
                    HStack {
                        Button("Choose Time…") {
                            client = row.client
                            selection = .init(period: row.period, mode: .schedule(row.visit))
                        }
                        .accessibilityIdentifier("away.choose")
                        Button("Skip…") {
                            client = row.client
                            selection = .init(period: row.period, mode: .skip(row.visit))
                        }
                        .accessibilityIdentifier("away.decline")
                    }
                    .buttonStyle(.borderless)
                }
                .id(row.id)
            }
        }
        .sheet(item: $selection) { request in
            if let client {
                AwayEditor(store: store, client: client, request: request, record: record) { _ in
                    didSave()
                }
            }
        }
    }
}

private struct AwayEditor: View {
    let store: PracticeStore
    let client: Client
    let request: AwayRequest
    let record: (AwayEditReceipt) -> Void
    let saved: (AwayPeriod) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var first: Date
    @State private var last: Date
    @State private var review: AwayReview?
    @State private var error: String?
    private var text: AwayText { AwayText(zone: store.timeZone) }

    init(store: PracticeStore, client: Client, request: AwayRequest, record: @escaping (AwayEditReceipt) -> Void,
         saved: @escaping (AwayPeriod) -> Void) {
        self.store = store
        self.client = client
        self.request = request
        self.record = record
        self.saved = saved
        let text = AwayText(zone: store.timeZone)
        let from = request.period.flatMap { text.day($0.firstDate) } ?? store.awayToday
        let to = request.period.flatMap { text.day($0.lastDate) } ?? from
        if case .schedule(let visit) = request.mode {
            _first = State(initialValue: (try? visit.time(in: store.timeZone).start) ?? from)
        } else { _first = State(initialValue: from) }
        _last = State(initialValue: to)
    }

    private var title: String {
        switch request.mode {
        case .dates: request.period == nil ? "Mark Away" : "Edit Dates"
        case .all: "Restore Visits"
        case .restore: "Restore Visit"
        case .skip: "Skip Visit"
        case .schedule: "Choose Time"
        }
    }

    private var saveTitle: String {
        switch request.mode {
        case .dates: return request.period == nil ? "Mark Away" : "Save Changes"
        case .all: return review?.changes.contains { $0.status == .restored } == true ? "Restore Available Visits" : "End Time Away"
        case .restore: return review?.changes.first?.status == .needsTime ? "Add to Needs Attention" : "Restore Visit"
        case .skip: return "Skip Visit"
        case .schedule: return "Save Visit"
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text(title).font(.title2.bold()).accessibilityAddTraits(.isHeader)
            Text(client.name).font(.headline)
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    if let review {
                        summary(review)
                    } else if case .dates = request.mode {
                        DatePicker("First day", selection: $first, displayedComponents: .date)
                            .onChange(of: first) { if last < first { last = first } }
                        DatePicker("Last day", selection: $last, in: text.calendar.startOfDay(for: first)..., displayedComponents: .date)
                    } else if case .schedule(let visit) = request.mode {
                        Text("Previously \(text.label(visit))").foregroundStyle(.secondary)
                        DatePicker("New time", selection: $first, displayedComponents: [.date, .hourAndMinute])
                        if visit.locked { Text("Changing the time removes the lock.") }
                    }
                    if let error { Text(error).foregroundStyle(.red) }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            Divider()
            HStack {
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Spacer()
                if review != nil {
                    if case .dates = request.mode { Button("Back") { review = nil } }
                    Button(saveTitle) { save() }.keyboardShortcut(.defaultAction).accessibilityIdentifier("away.save")
                } else {
                    Button("Review Visits") { preview() }.keyboardShortcut(.defaultAction).accessibilityIdentifier("away.review")
                }
            }
        }
        .padding(22)
        .environment(\.timeZone, store.timeZone)
        .environment(\.calendar, text.calendar)
        #if os(macOS)
        .frame(width: 490, height: 440)
        #endif
        .onAppear {
            switch request.mode {
            case .dates, .schedule: break
            default: preview()
            }
        }
    }

    @ViewBuilder private func summary(_ review: AwayReview) -> some View {
        if case .dates = request.mode { Text(text.dates(review.period)).fontWeight(.medium) }
        if case .all = request.mode { Text("End this time away and restore the available visits.") }
        if case .schedule(let visit) = request.mode {
            Text("Book \(text.label(first, minutes: visit.duration))")
            Button("Change Time") { self.review = nil }
        } else {
            if review.changes.isEmpty { Text("No upcoming visits will change.") }
            ForEach(review.changes) { visit in
                Divider()
                Text(text.label(visit)).fontWeight(.medium)
                if let name = visit.sharedVisit {
                    Text("\(name) · \(visit.status == .restored ? "Rejoin" : "Mark away") · The visit stays on the calendar.")
                } else {
                    HStack {
                        if visit.locked { Label("Locked", systemImage: "lock.fill") }
                        Text(visit.repeating ? "Repeating" : "One-time")
                    }.font(.callout).foregroundStyle(.secondary)
                    switch visit.status {
                    case .skipped, .declined: Text("Skip without charge")
                    case .restored: Text("Restore at this time")
                    case .needsTime:
                        Label("Needs a new time", systemImage: "exclamationmark.circle").foregroundStyle(.orange)
                        if let reason = review.conflicts[visit.id] { Text(reason) }
                    }
                }
            }
            if review.changes.contains(where: { $0.status == .needsTime }) {
                Text("Unavailable times stay unscheduled. Choose a time or skip the visit in Day or on the client card.")
            }
        }
    }

    private func preview() {
        do {
            let action: AwayChange
            switch request.mode {
            case .dates:
                action = .dates(first: AppointmentTime.dayKey(first, in: text.calendar),
                                last: AppointmentTime.dayKey(last, in: text.calendar))
            case .all: action = .restoreAll
            case .restore(let visit): action = .restore(visit.id)
            case .skip(let visit): action = .skip(visit.id)
            case .schedule(let visit):
                let parts = text.calendar.dateComponents([.hour, .minute], from: first)
                let time = try AppointmentTime(day: first, minuteOfDay: (parts.hour ?? 0) * 60 + (parts.minute ?? 0),
                                               zone: store.timeZone, duration: visit.duration)
                action = .restore(visit.id, at: time)
            }
            review = try store.previewAway(for: client.id, replacing: request.period, change: action)
            error = nil
        } catch { self.error = (error as? AwayError)?.localizedDescription ?? "Couldn’t review the visits. Try again." }
    }

    private func save() {
        guard let review else { return }
        do {
            let result = try store.saveAway(review, recording: record)
            saved(result)
            dismiss()
        } catch {
            self.review = nil
            self.error = (error as? AwayError)?.localizedDescription ?? "Couldn’t save the changes. Review the visits and try again."
        }
    }
}
