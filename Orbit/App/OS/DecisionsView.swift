import SwiftUI

// MARK: - The Black Box (ORBIT OS): decisions written down before the outcome, then reviewed against reality.

struct DecisionsView: View {
    @Environment(\.dismiss) private var dismiss

    @State private var items: [Decision] = []
    @State private var due: Set<String> = []
    @State private var loaded = false
    @State private var failure: String?
    @State private var adding = false
    @State private var opened: Decision?

    var body: some View {
        ZStack {
            // ORBIT HOLO: the screen stands on the 3D stage, rendered once (a still: zero ongoing cost)
            HoloStage(hero: .diamond, energy: 0.4, tint: .holoViolet, still: true, paused: adding || opened != nil, camera: .low)
                .ignoresSafeArea()
                .accessibilityHidden(true)
            ScrollView {
                VStack(alignment: .leading, spacing: 22) {
                    header
                    content
                }
                .padding(.horizontal, 20)
                .padding(.top, 12)
                .padding(.bottom, 40)
            }
            .refreshable { await load() }
        }
        .preferredColorScheme(.dark)
        .task {
            if !loaded { await load() }
        }
        .sheet(isPresented: $adding) {
            DecisionFormSheet(onSaved: { reload() })
        }
        .sheet(item: $opened) { d in
            DecisionDetailSheet(decision: d, due: due.contains(d.id), onChange: { updated in replace(updated) })
        }
    }

    // MARK: header

    private var header: some View {
        HStack(alignment: .top, spacing: 10) {
            VStack(alignment: .leading, spacing: 6) {
                HoloLabel("THE BLACK BOX", tint: .holoLilac)
                Text("Decisions")
                    .font(.system(size: 30, weight: .light))
                    .foregroundStyle(.white)
                Text(summaryLine)
                    .font(.footnote)
                    .foregroundStyle(.white.opacity(0.5))
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 8)
            Button {
                Haptics.tap()
                adding = true
            } label: {
                Image(systemName: "plus")
                    .font(.system(size: 17, weight: .bold))
                    .foregroundStyle(.black)
                    .frame(width: 44, height: 44)
                    .background(Color.holoLilac, in: Circle())
            }
            .buttonStyle(PressScale())
            .accessibilityLabel("Log a decision")
            DecisionCloseButton { dismiss() }
        }
    }

    private var summaryLine: String {
        if !loaded || (failure != nil && items.isEmpty) {
            return "Write the call down before you know the outcome."
        }
        let n = items.count
        let logged = n == 1 ? "1 decision logged" : "\(n) decisions logged"
        let d = dueItems.count
        if d == 0 { return logged }
        return "\(logged) · \(d) due for review"
    }

    // MARK: list

    @ViewBuilder
    private var content: some View {
        if !loaded {
            HStack(spacing: 10) {
                ProgressView().tint(.holoLilac)
                Text("Opening the Black Box…")
                    .font(.subheadline)
                    .foregroundStyle(.white.opacity(0.6))
            }
            .frame(maxWidth: .infinity, minHeight: 200)
        } else if let failure, items.isEmpty {
            DecisionErrorCard(message: failure, retry: { reload() })
        } else if items.isEmpty {
            emptyState
        } else {
            if let failure {
                DecisionErrorCard(message: failure, retry: { reload() })
            }
            if !dueItems.isEmpty {
                section("REVIEW DUE", tint: .orbitWarm, items: dueItems, due: true)
            }
            if !openItems.isEmpty {
                section("OPEN", tint: .holoLilac, items: openItems, due: false)
            }
            if !reviewedItems.isEmpty {
                section("REVIEWED", tint: .orbitGood, items: reviewedItems, due: false)
            }
        }
    }

    private func section(_ title: String, tint: Color, items list: [Decision], due isDue: Bool) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                HoloLabel(title, tint: tint)
                Text(String(list.count))
                    .font(.system(size: 10, weight: .heavy, design: .monospaced))
                    .foregroundStyle(tint.opacity(0.6))
            }
            ForEach(list) { d in
                Button {
                    Haptics.tap()
                    opened = d
                } label: {
                    DecisionRow(decision: d, due: isDue)
                }
                .buttonStyle(PressScale())
            }
        }
    }

    private var emptyState: some View {
        VStack(spacing: 14) {
            Image(systemName: "archivebox")
                .font(.system(size: 34, weight: .light))
                .foregroundStyle(Color.holoLilac)
            Text("Nothing in the Black Box yet.")
                .font(.headline)
                .foregroundStyle(.white)
            Text("Log a decision before you know how it turns out. On the review date, record what happened and Rose writes the lesson.")
                .font(.footnote)
                .foregroundStyle(.white.opacity(0.55))
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
            Button {
                Haptics.tap()
                adding = true
            } label: {
                Text("Log a decision")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.black)
                    .padding(.horizontal, 22)
                    .frame(minHeight: 44)
                    .background(Color.holoLilac, in: Capsule())
            }
            .buttonStyle(PressScale())
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 36)
        .padding(.horizontal, 20)
        .holoGlass(20, tint: .holoLilac)
    }

    private var dueItems: [Decision] {
        let list = items.filter { due.contains($0.id) && $0.status != "reviewed" }
        return list.sorted { $0.reviewOn < $1.reviewOn }
    }

    private var openItems: [Decision] {
        let list = items.filter { !due.contains($0.id) && $0.status != "reviewed" }
        return list.sorted { $0.reviewOn < $1.reviewOn }
    }

    private var reviewedItems: [Decision] {
        let list = items.filter { $0.status == "reviewed" }
        return list.sorted { $0.t > $1.t }
    }

    // MARK: data

    private func reload() {
        Task { @MainActor in
            await load()
        }
    }

    @MainActor
    private func load() async {
        do {
            let page = try await OrbitOS.decisions()
            items = page.items
            due = Set(page.due)
            failure = nil
        } catch {
            if Task.isCancelled { return }
            failure = OrbitOS.explain(error)
        }
        loaded = true
    }

    private func replace(_ d: Decision) {
        if let i = items.firstIndex(where: { $0.id == d.id }) {
            items[i] = d
        } else {
            items.insert(d, at: 0)
        }
        if d.status == "reviewed" || !d.outcome.isEmpty {
            due.remove(d.id)
        }
    }
}

// MARK: - New decision form

private struct DecisionFormSheet: View {
    let onSaved: () -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var decision = ""
    @State private var reasoning = ""
    @State private var assumptions = ""
    @State private var expected = ""
    @State private var confidence = "medium"
    @State private var alternatives = ""
    @State private var reviewOn = DecisionDates.inDays(30)
    @State private var saving = false
    @State private var failure: String?

    private var canSave: Bool {
        !saving && !DecisionText.clean(decision).isEmpty
    }

    var body: some View {
        NavigationStack {
            Form {
                whatSection
                whySection
                outcomeSection
                reviewSection
                if let failure {
                    Section {
                        Label(failure, systemImage: "exclamationmark.triangle.fill")
                            .foregroundStyle(Color.orbitWarm)
                    }
                    .listRowBackground(DecisionStyle.rowFill)
                }
            }
            .scrollContentBackground(.hidden)
            .scrollDismissesKeyboard(.interactively)
            .background(CoreBackdrop())
            .navigationTitle("Log a decision")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                        .disabled(saving)
                }
                ToolbarItem(placement: .confirmationAction) {
                    if saving {
                        ProgressView().tint(.holoLilac)
                    } else {
                        Button("Save") { save() }
                            .fontWeight(.semibold)
                            .disabled(!canSave)
                    }
                }
            }
        }
        .tint(Color.holoLilac)
        .preferredColorScheme(.dark)
        .interactiveDismissDisabled(saving)
    }

    private var whatSection: some View {
        Section {
            TextField("What did you decide?", text: $decision, axis: .vertical)
                .lineLimit(2...6)
        } header: {
            HoloLabel("DECISION", tint: .holoLilac)
        }
        .listRowBackground(DecisionStyle.rowFill)
    }

    private var whySection: some View {
        Group {
            Section {
                DecisionEditor(text: $reasoning, placeholder: "Why this, why now")
            } header: {
                HoloLabel("REASONING", tint: .holoLilac)
            }
            .listRowBackground(DecisionStyle.rowFill)

            Section {
                DecisionEditor(text: $assumptions, placeholder: "One assumption per line")
            } header: {
                HoloLabel("ASSUMPTIONS", tint: .holoLilac)
            } footer: {
                Text("One per line. Rose checks these against what really happens.")
            }
            .listRowBackground(DecisionStyle.rowFill)
        }
    }

    private var outcomeSection: some View {
        Group {
            Section {
                TextField("What happens if you're right?", text: $expected, axis: .vertical)
                    .lineLimit(2...6)
            } header: {
                HoloLabel("EXPECTED OUTCOME", tint: .holoLilac)
            }
            .listRowBackground(DecisionStyle.rowFill)

            Section {
                Picker("Confidence", selection: $confidence) {
                    ForEach(DecisionStyle.levels, id: \.self) { level in
                        Text(level.capitalized).tag(level)
                    }
                }
                .pickerStyle(.segmented)
            } header: {
                HoloLabel("CONFIDENCE", tint: .holoLilac)
            }
            .listRowBackground(DecisionStyle.rowFill)

            Section {
                DecisionEditor(text: $alternatives, placeholder: "One alternative per line")
            } header: {
                HoloLabel("ALTERNATIVES CONSIDERED", tint: .holoLilac)
            }
            .listRowBackground(DecisionStyle.rowFill)
        }
    }

    private var reviewSection: some View {
        Section {
            DatePicker("Review on", selection: $reviewOn, in: Date()..., displayedComponents: .date)
        } header: {
            HoloLabel("REVIEW", tint: .holoLilac)
        } footer: {
            Text("On this date the decision shows up under Review due.")
        }
        .listRowBackground(DecisionStyle.rowFill)
    }

    private func save() {
        let text = DecisionText.clean(decision)
        guard !text.isEmpty, !saving else { return }
        Haptics.tap()
        saving = true
        failure = nil
        let why = DecisionText.clean(reasoning)
        let assumed = DecisionText.lines(assumptions)
        let expect = DecisionText.clean(expected)
        let level = confidence
        let others = DecisionText.lines(alternatives)
        let review = DecisionDates.dayFormat.string(from: reviewOn)
        Task { @MainActor in
            do {
                let saved = try await OrbitOS.addDecision(decision: text, reasoning: why, assumptions: assumed,
                                                          expected: expect, confidence: level,
                                                          alternatives: others, reviewOn: review)
                saving = false
                onSaved()
                if saved != nil {
                    SoundFX.shared.play(.done)
                    dismiss()
                } else {
                    SoundFX.shared.play(.error)
                    failure = "Rose's PC didn't confirm the save. Check the list before logging it again."
                }
            } catch {
                saving = false
                SoundFX.shared.play(.error)
                failure = OrbitOS.explain(error)
            }
        }
    }
}

// MARK: - Detail + review

private struct DecisionDetailSheet: View {
    let due: Bool
    let onChange: (Decision) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var current: Decision
    @State private var outcome = ""
    @State private var reviewing = false
    @State private var startedAt = Date()
    @State private var failure: String?

    init(decision: Decision, due: Bool, onChange: @escaping (Decision) -> Void) {
        self.due = due
        self.onChange = onChange
        _current = State(initialValue: decision)
    }

    private var reviewed: Bool { current.status == "reviewed" || !current.outcome.isEmpty }
    private var canReview: Bool { !reviewing && !DecisionText.clean(outcome).isEmpty }

    var body: some View {
        ZStack {
            CoreBackdrop()
            ScrollViewReader { proxy in
                ScrollView {
                    VStack(alignment: .leading, spacing: 18) {
                        top
                        facts
                        if !current.lesson.isEmpty {
                            lessonCard.id("lesson")
                        } else if reviewed {
                            Text("No lesson came back for this one.")
                                .font(.footnote)
                                .foregroundStyle(.white.opacity(0.45))
                        }
                        details
                        if !reviewed {
                            recordPanel
                        }
                    }
                    .padding(20)
                }
                .scrollDismissesKeyboard(.interactively)
                .onChange(of: current.lesson) { _, lesson in
                    guard !lesson.isEmpty else { return }
                    withAnimation(.easeOut(duration: 0.35)) {
                        proxy.scrollTo("lesson", anchor: .top)
                    }
                }
            }
        }
        .preferredColorScheme(.dark)
        .presentationDragIndicator(.visible)
    }

    private var kicker: String {
        if reviewed { return "REVIEWED" }
        return due ? "REVIEW DUE" : "OPEN DECISION"
    }

    private var kickerTint: Color {
        if reviewed { return .orbitGood }
        return due ? .orbitWarm : .holoLilac
    }

    private var top: some View {
        HStack(alignment: .top, spacing: 12) {
            VStack(alignment: .leading, spacing: 8) {
                HoloLabel(kicker, tint: kickerTint)
                Text(current.decision.isEmpty ? "Untitled decision" : current.decision)
                    .font(.system(size: 24, weight: .light))
                    .foregroundStyle(.white)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 8)
            DecisionCloseButton { dismiss() }
        }
    }

    private var datesLine: String {
        var parts: [String] = []
        let logged = DecisionDates.show(t: current.t)
        if !logged.isEmpty { parts.append("Logged \(logged)") }
        let review = DecisionDates.show(day: current.reviewOn)
        if !review.isEmpty { parts.append("Review \(review)") }
        return parts.joined(separator: " · ")
    }

    private var facts: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                DecisionChip(text: "\(current.confidence) confidence", tint: DecisionStyle.tint(current.confidence))
                DecisionChip(text: reviewed ? "reviewed" : "open", tint: reviewed ? .orbitGood : .holoLilac)
            }
            if !datesLine.isEmpty {
                Text(datesLine)
                    .font(.caption)
                    .foregroundStyle(due && !reviewed ? Color.orbitWarm : Color.white.opacity(0.5))
            }
        }
    }

    private var lessonCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            HoloLabel("THE LESSON", tint: .holoMagenta)
            Text(current.lesson)
                .font(.system(size: 19, weight: .regular))
                .foregroundStyle(Color.holoIce)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(18)
        .background(Color.holoMagenta.opacity(0.14), in: RoundedRectangle(cornerRadius: 20, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 20, style: .continuous).stroke(Color.holoMagenta.opacity(0.7), lineWidth: 1))
    }

    private var details: some View {
        VStack(alignment: .leading, spacing: 20) {
            DecisionBlock(title: "REASONING", text: current.reasoning)
            DecisionLines(title: "ASSUMPTIONS", lines: current.assumptions)
            DecisionBlock(title: "EXPECTED OUTCOME", text: current.expected)
            DecisionLines(title: "ALTERNATIVES CONSIDERED", lines: current.alternatives)
            if !current.outcome.isEmpty {
                DecisionBlock(title: "WHAT HAPPENED", text: current.outcome)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(18)
        .holoGlass(20, tint: .holoLilac)
    }

    private var recordPanel: some View {
        VStack(alignment: .leading, spacing: 12) {
            HoloLabel("RECORD OUTCOME", tint: .holoMagenta)
            Text("What actually happened? Rose compares it with your assumptions and writes the lesson.")
                .font(.footnote)
                .foregroundStyle(.white.opacity(0.55))
                .fixedSize(horizontal: false, vertical: true)
            DecisionEditor(text: $outcome, placeholder: "What happened…")
                .padding(8)
                .holoGlass(14, tint: .holoViolet, blur: false)
                .disabled(reviewing)
            if let failure {
                Label(failure, systemImage: "exclamationmark.triangle.fill")
                    .font(.footnote)
                    .foregroundStyle(Color.orbitWarm)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Button {
                review()
            } label: {
                recordLabel
            }
            .buttonStyle(PressScale())
            .disabled(!canReview)
        }
        .padding(16)
        .holoGlass(20, tint: .holoMagenta)
    }

    private var recordLabel: some View {
        let fill: Color = canReview || reviewing ? .holoMagenta : Color.holoMagenta.opacity(0.35)
        return HStack(spacing: 10) {
            if reviewing {
                ProgressView().tint(.black)
                Text("Rose is writing the lesson")
                DecisionElapsed(since: startedAt)
            } else {
                Image(systemName: "checkmark.seal.fill")
                Text("Record outcome")
            }
        }
        .font(.headline)
        .foregroundStyle(.black)
        .lineLimit(1)
        .minimumScaleFactor(0.8)
        .padding(.horizontal, 12)
        .frame(maxWidth: .infinity, minHeight: 50)
        .background(fill, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
    }

    private func review() {
        let text = DecisionText.clean(outcome)
        guard !text.isEmpty, !reviewing else { return }
        Haptics.tap()
        reviewing = true
        startedAt = Date()
        failure = nil
        let id = current.id
        Task { @MainActor in
            do {
                let updated = try await OrbitOS.reviewDecision(id: id, outcome: text)
                reviewing = false
                if let updated {
                    SoundFX.shared.play(.done)
                    withAnimation(.easeOut(duration: 0.35)) {
                        current = updated
                    }
                    onChange(updated)
                    outcome = ""
                } else {
                    SoundFX.shared.play(.error)
                    failure = "Rose's PC didn't send the reviewed decision back. Pull to refresh the Black Box to check."
                }
            } catch {
                reviewing = false
                SoundFX.shared.play(.error)
                failure = OrbitOS.explain(error)
            }
        }
    }
}

// MARK: - Pieces

private struct DecisionRow: View {
    let decision: Decision
    let due: Bool

    var body: some View {
        let tint: Color = due ? .orbitWarm : .holoLilac
        let dateInk: Color = due ? .orbitWarm : Color.white.opacity(0.45)
        VStack(alignment: .leading, spacing: 10) {
            Text(decision.decision.isEmpty ? "Untitled decision" : decision.decision)
                .font(.headline)
                .foregroundStyle(.white)
                .multilineTextAlignment(.leading)
                .lineLimit(3)
            if !decision.expected.isEmpty {
                Text("Expected: \(decision.expected)")
                    .font(.subheadline)
                    .foregroundStyle(.white.opacity(0.6))
                    .multilineTextAlignment(.leading)
                    .lineLimit(2)
            }
            HStack(spacing: 8) {
                DecisionChip(text: decision.confidence, tint: DecisionStyle.tint(decision.confidence))
                if decision.status == "reviewed" {
                    DecisionChip(text: "reviewed", tint: .orbitGood)
                }
                Spacer(minLength: 4)
                Text(dateLine)
                    .font(.caption)
                    .foregroundStyle(dateInk)
                    .lineLimit(1)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(16)
        .holoGlass(18, tint: tint)
        .contentShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
    }

    private var dateLine: String {
        if decision.status == "reviewed" {
            let logged = DecisionDates.show(t: decision.t)
            return logged.isEmpty ? "Reviewed" : "Logged \(logged)"
        }
        let review = DecisionDates.show(day: decision.reviewOn)
        if review.isEmpty { return "No review date" }
        return due ? "Was due \(review)" : "Review \(review)"
    }
}

private struct DecisionChip: View {
    let text: String
    let tint: Color

    var body: some View {
        Text(text.uppercased())
            .font(.system(size: 9, weight: .heavy, design: .monospaced))
            .tracking(1.2)
            .foregroundStyle(tint)
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .background(tint.opacity(0.12), in: Capsule())
            .overlay(Capsule().stroke(tint.opacity(0.45), lineWidth: 0.6))
            .lineLimit(1)
    }
}

private struct DecisionBlock: View {
    let title: String
    let text: String

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HoloLabel(title, tint: .holoLilac)
            if text.isEmpty {
                Text("None recorded.")
                    .font(.subheadline)
                    .foregroundStyle(.white.opacity(0.35))
            } else {
                Text(text)
                    .font(.body)
                    .foregroundStyle(.white.opacity(0.88))
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

private struct DecisionLines: View {
    let title: String
    let lines: [String]

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HoloLabel(title, tint: .holoLilac)
            if lines.isEmpty {
                Text("None recorded.")
                    .font(.subheadline)
                    .foregroundStyle(.white.opacity(0.35))
            } else {
                ForEach(Array(lines.enumerated()), id: \.offset) { pair in
                    HStack(alignment: .firstTextBaseline, spacing: 10) {
                        Text(String(pair.offset + 1))
                            .font(.system(size: 11, weight: .heavy, design: .monospaced))
                            .foregroundStyle(Color.holoLilac)
                            .frame(width: 18, alignment: .leading)
                        Text(pair.element)
                            .font(.body)
                            .foregroundStyle(.white.opacity(0.88))
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// A TextEditor with a placeholder (TextEditor has none of its own).
private struct DecisionEditor: View {
    @Binding var text: String
    let placeholder: String

    var body: some View {
        TextEditor(text: $text)
            .frame(minHeight: 90)
            .scrollContentBackground(.hidden)
            .foregroundStyle(.white)
            .overlay(alignment: .topLeading) {
                if text.isEmpty {
                    Text(placeholder)
                        .foregroundStyle(.white.opacity(0.3))
                        .padding(.top, 8)
                        .padding(.leading, 5)
                        .allowsHitTesting(false)
                }
            }
    }
}

/// Real seconds since `since`, ticking once a second.
private struct DecisionElapsed: View {
    let since: Date

    var body: some View {
        TimelineView(.periodic(from: since, by: 1)) { context in
            let seconds = max(0, Int(context.date.timeIntervalSince(since)))
            Text("\(seconds) s").monospacedDigit()
        }
    }
}

private struct DecisionErrorCard: View {
    let message: String
    let retry: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Label(message, systemImage: "exclamationmark.triangle.fill")
                .font(.callout)
                .foregroundStyle(Color.orbitWarm)
                .fixedSize(horizontal: false, vertical: true)
            Button {
                Haptics.tap()
                retry()
            } label: {
                Text("Retry")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.black)
                    .padding(.horizontal, 20)
                    .frame(minHeight: 44)
                    .background(Color.orbitWarm, in: Capsule())
            }
            .buttonStyle(PressScale())
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(14)
        .holoGlass(16, tint: .orbitWarm)
    }
}

private struct DecisionCloseButton: View {
    let action: () -> Void

    var body: some View {
        Button {
            Haptics.tap()
            action()
        } label: {
            Image(systemName: "xmark")
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(.white.opacity(0.85))
                .frame(width: 44, height: 44)
                .background(Holo.orbFill(.holoViolet), in: Circle())
                .overlay(Circle().stroke(Color.white.opacity(0.12), lineWidth: 0.6))
                .contentShape(Circle())
        }
        .buttonStyle(PressScale())
        .accessibilityLabel("Close")
    }
}

private enum DecisionStyle {
    static let levels = ["low", "medium", "high"]
    static let rowFill = Color.holoNight.opacity(0.75)

    static func tint(_ confidence: String) -> Color {
        switch confidence.lowercased() {
        case "high": return .holoLilac
        case "low": return .orbitWarm
        default: return .holoMagenta
        }
    }
}

private enum DecisionText {
    static func clean(_ raw: String) -> String {
        raw.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// One entry per non-empty line.
    static func lines(_ raw: String) -> [String] {
        let parts = raw.components(separatedBy: .newlines)
        let trimmed = parts.map { $0.trimmingCharacters(in: .whitespaces) }
        return trimmed.filter { !$0.isEmpty }
    }
}

private enum DecisionDates {
    /// The server's review_on format.
    static let dayFormat: DateFormatter = {
        let f = DateFormatter()
        f.calendar = Calendar(identifier: .gregorian)
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = TimeZone.current
        f.dateFormat = "yyyy-MM-dd"
        return f
    }()

    static let showFormat: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "MMM d, yyyy"
        return f
    }()

    static func inDays(_ days: Int) -> Date {
        let now = Date()
        let later = Calendar.current.date(byAdding: .day, value: days, to: now)
        return later ?? now.addingTimeInterval(Double(days) * 86_400)
    }

    /// "2026-12-27" -> "Dec 27, 2026" (the raw text if it isn't a date).
    static func show(day raw: String) -> String {
        let s = raw.trimmingCharacters(in: .whitespaces)
        guard let date = dayFormat.date(from: String(s.prefix(10))) else { return s }
        return showFormat.string(from: date)
    }

    /// Epoch seconds -> "Nov 27, 2026" ("" when unknown).
    static func show(t: Double) -> String {
        guard t > 0 else { return "" }
        return showFormat.string(from: Date(timeIntervalSince1970: t))
    }
}
