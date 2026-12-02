import SwiftUI

// MARK: - What Rose remembers (ORBIT OS): search, filter, teach, correct and forget Rose's long-term memory.

struct MemoryView: View {
    @Environment(\.dismiss) private var dismiss

    @State private var items: [MemoryItem] = []
    @State private var total: Int?
    @State private var byKind: [String: Int] = [:]
    @State private var kind = ""
    @State private var query = ""
    @State private var loading = false
    @State private var loaded = false
    @State private var failure: String?
    @State private var generation = 0
    @State private var loadTask: Task<Void, Never>?

    @State private var correcting: MemoryItem?
    @State private var forgetting: MemoryItem?
    @State private var actionError: String?

    @State private var teachText = ""
    @State private var teachKind = "fact"
    @State private var teaching = false
    @FocusState private var teachFocused: Bool

    private let pageSize = 60

    var body: some View {
        ZStack {
            // ORBIT HOLO: the screen stands on the 3D stage, rendered once (a still: zero ongoing cost)
            HoloStage(hero: .galaxy, energy: 0.4, tint: .holoViolet, still: true, paused: correcting != nil, camera: .low)
                .ignoresSafeArea()
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 14) {
                header
                kindChips
                searchField
                if let actionError {
                    MemoryErrorCard(message: actionError, actionTitle: "OK", action: { self.actionError = nil })
                        .padding(.horizontal, 20)
                }
                if let failure, !items.isEmpty {
                    MemoryErrorCard(message: failure, action: { reload() })
                        .padding(.horizontal, 20)
                }
                content
            }
        }
        .safeAreaInset(edge: .bottom, spacing: 0) { teachBar }
        .preferredColorScheme(.dark)
        .task {
            if !loaded { await load() }
        }
        .onChange(of: query) { _, _ in
            reload(after: 400_000_000)
        }
        .onDisappear { loadTask?.cancel() }
        .sheet(item: $correcting) { item in
            MemoryCorrectSheet(item: item, onSaved: { reload() })
        }
        .confirmationDialog("Forget this memory?", isPresented: forgetShown, titleVisibility: .visible,
                            presenting: forgetting) { item in
            Button("Forget", role: .destructive) { forget(item) }
            Button("Cancel", role: .cancel) {}
        } message: { item in
            Text(item.text)
        }
    }

    // MARK: header + filters

    private var header: some View {
        HStack(alignment: .top, spacing: 12) {
            VStack(alignment: .leading, spacing: 6) {
                HoloLabel("WHAT ROSE REMEMBERS", tint: .holoMagenta)
                Text(totalLine)
                    .font(.system(size: 28, weight: .light))
                    .foregroundStyle(Holo.title)
                Text("Teach her. Correct her. Make her forget.")
                    .font(.footnote)
                    .foregroundStyle(.white.opacity(0.5))
            }
            Spacer(minLength: 8)
            MemoryCloseButton { dismiss() }
        }
        .padding(.horizontal, 20)
        .padding(.top, 12)
    }

    private var totalLine: String {
        guard let total else { return "– memories" }
        if total == 1 { return "1 memory" }
        return "\(total.formatted()) memories"
    }

    private var sortedKinds: [String] {
        let counts = byKind
        return counts.keys.sorted { a, b in
            let ca = counts[a] ?? 0
            let cb = counts[b] ?? 0
            if ca != cb { return ca > cb }
            return a < b
        }
    }

    private var kindChips: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                MemoryFilterChip(title: "ALL", count: total, tint: .holoIce, selected: kind.isEmpty) { pick("") }
                ForEach(sortedKinds, id: \.self) { k in
                    MemoryFilterChip(title: k, count: byKind[k], tint: MemoryKindStyle.tint(k), selected: kind == k) {
                        pick(k)
                    }
                }
            }
            .padding(.horizontal, 20)
        }
    }

    private var searchField: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass")
                .foregroundStyle(Color.holoLilac.opacity(0.85))
            TextField("Search what Rose remembers", text: $query)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .submitLabel(.search)
                .onSubmit { reload() }
                .foregroundStyle(.white)
            if loading && loaded {
                ProgressView().controlSize(.small).tint(.holoLilac)
            }
            if !query.isEmpty {
                Button {
                    Haptics.tap()
                    query = ""
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundStyle(.white.opacity(0.4))
                        .frame(width: 44, height: 44)
                        .contentShape(Rectangle())
                }
                .accessibilityLabel("Clear search")
            }
        }
        .padding(.leading, 14)
        .padding(.trailing, 4)
        .frame(minHeight: 48)
        .holoGlass(16, tint: .holoLilac)
        .padding(.horizontal, 20)
    }

    // MARK: list + states

    @ViewBuilder
    private var content: some View {
        if !loaded {
            MemoryStatus(spinner: true, title: "Opening Rose's memory…", detail: nil)
        } else if let failure, items.isEmpty {
            VStack(spacing: 0) {
                MemoryErrorCard(message: failure, action: { reload() })
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 20)
        } else if items.isEmpty {
            MemoryStatus(spinner: false, title: emptyTitle, detail: "Teach her something below and it shows up here.")
        } else {
            list
        }
    }

    private var emptyTitle: String {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines)
        if !q.isEmpty { return "Nothing matches \"\(q)\"." }
        if !kind.isEmpty { return "No \(kind) memories yet." }
        return "Rose hasn't saved anything yet."
    }

    private var list: some View {
        List {
            ForEach(items) { item in
                MemoryRow(item: item)
                    .listRowBackground(Color.clear)
                    .listRowSeparatorTint(Color.white.opacity(0.08))
                    .listRowInsets(EdgeInsets(top: 12, leading: 20, bottom: 12, trailing: 20))
                    .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                        Button {
                            Haptics.tap()
                            forgetting = item
                        } label: {
                            Label("Forget", systemImage: "trash")
                        }
                        .tint(Color.orbitHot)
                        Button {
                            Haptics.tap()
                            correcting = item
                        } label: {
                            Label("Correct", systemImage: "pencil")
                        }
                        .tint(Color.holoLilac)
                    }
            }
            if items.count >= pageSize {
                Text("Showing the first \(items.count). Search to find the rest.")
                    .font(.caption)
                    .foregroundStyle(.white.opacity(0.4))
                    .frame(maxWidth: .infinity)
                    .listRowBackground(Color.clear)
                    .listRowSeparator(.hidden)
            }
        }
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
        .scrollDismissesKeyboard(.interactively)
        .refreshable {
            loadTask?.cancel()
            await load()
        }
    }

    // MARK: teach bar

    private var canTeach: Bool {
        !teaching && !teachText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    private var teachBar: some View {
        let sendFill: Color = canTeach || teaching ? .holoMagenta : Color.holoMagenta.opacity(0.35)
        return VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                HoloLabel("TEACH ROSE", tint: .holoMagenta)
                Spacer(minLength: 8)
                Picker("Kind", selection: $teachKind) {
                    ForEach(MemoryKindStyle.teachable, id: \.self) { k in
                        Text(k.capitalized).tag(k)
                    }
                }
                .pickerStyle(.menu)
                .tint(Color.holoMagenta)
            }
            HStack(alignment: .bottom, spacing: 10) {
                TextField("Something Rose should remember", text: $teachText, axis: .vertical)
                    .lineLimit(1...4)
                    .focused($teachFocused)
                    .foregroundStyle(.white)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 12)
                    .holoGlass(16, tint: .holoMagenta)
                Button {
                    teach()
                } label: {
                    ZStack {
                        if teaching {
                            ProgressView().tint(.black)
                        } else {
                            Image(systemName: "arrow.up")
                                .font(.system(size: 17, weight: .bold))
                                .foregroundStyle(.black)
                        }
                    }
                    .frame(width: 44, height: 44)
                    .background(sendFill, in: Circle())
                }
                .buttonStyle(PressScale())
                .disabled(!canTeach)
                .accessibilityLabel("Teach Rose")
            }
        }
        .padding(.horizontal, 20)
        .padding(.top, 10)
        .padding(.bottom, 8)
        .background(Color.holoNight.opacity(0.96))
        .overlay(alignment: .top) {
            Rectangle().fill(Color.white.opacity(0.08)).frame(height: 0.5)
        }
    }

    // MARK: actions

    private var forgetShown: Binding<Bool> {
        Binding(get: { forgetting != nil }, set: { shown in
            if !shown { forgetting = nil }
        })
    }

    private func pick(_ k: String) {
        guard k != kind else { return }
        Haptics.select()
        kind = k
        reload()
    }

    /// Cancels any pending/in-flight search and starts a new one (after `delay` nanoseconds for typing).
    private func reload(after delay: UInt64 = 0) {
        loadTask?.cancel()
        loadTask = Task { @MainActor in
            if delay > 0 {
                try? await Task.sleep(nanoseconds: delay)
                if Task.isCancelled { return }
            }
            await load()
        }
    }

    @MainActor
    private func load() async {
        generation += 1
        let mine = generation
        loading = true
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines)
        let k = kind
        do {
            let page = try await OrbitOS.memories(query: q, kind: k, limit: pageSize)
            guard mine == generation, !Task.isCancelled else { return }
            items = page.items
            total = page.total
            byKind = page.byKind
            failure = nil
        } catch {
            guard mine == generation, !Task.isCancelled else { return }
            failure = OrbitOS.explain(error)
        }
        loaded = true
        loading = false
    }

    private func teach() {
        let text = teachText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, !teaching else { return }
        Haptics.tap()
        teaching = true
        actionError = nil
        let k = teachKind
        Task { @MainActor in
            do {
                let ok = try await OrbitOS.memory("add", text: text, kind: k)
                if ok {
                    SoundFX.shared.play(.done)
                    teachText = ""
                    teachFocused = false
                    reload()
                } else {
                    SoundFX.shared.play(.error)
                    actionError = "Rose's PC didn't save that. Try again."
                }
            } catch {
                SoundFX.shared.play(.error)
                actionError = OrbitOS.explain(error)
            }
            teaching = false
        }
    }

    private func forget(_ item: MemoryItem) {
        Haptics.tap()
        actionError = nil
        Task { @MainActor in
            do {
                let ok = try await OrbitOS.memory("forget", id: item.id)
                if ok {
                    SoundFX.shared.play(.done)
                    withAnimation(.easeOut(duration: 0.25)) {
                        items.removeAll { $0.id == item.id }
                    }
                    if let t = total { total = max(0, t - 1) }
                    let left = (byKind[item.kind] ?? 0) - 1
                    if left > 0 {
                        byKind[item.kind] = left
                    } else {
                        byKind[item.kind] = nil
                    }
                } else {
                    SoundFX.shared.play(.error)
                    actionError = "Rose's PC didn't forget it. Try again."
                }
            } catch {
                SoundFX.shared.play(.error)
                actionError = OrbitOS.explain(error)
            }
        }
    }
}

// MARK: - Correct sheet

private struct MemoryCorrectSheet: View {
    let item: MemoryItem
    let onSaved: () -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var text: String
    @State private var saving = false
    @State private var failure: String?

    init(item: MemoryItem, onSaved: @escaping () -> Void) {
        self.item = item
        self.onSaved = onSaved
        _text = State(initialValue: item.text)
    }

    private var trimmed: String { text.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var canSave: Bool { !saving && !trimmed.isEmpty && trimmed != item.text }

    var body: some View {
        let fill: Color = canSave || saving ? .holoLilac : Color.holoLilac.opacity(0.3)
        ZStack {
            CoreBackdrop()
            VStack(alignment: .leading, spacing: 16) {
                HStack(alignment: .top, spacing: 12) {
                    VStack(alignment: .leading, spacing: 6) {
                        HoloLabel("CORRECT MEMORY", tint: .holoLilac)
                        Text("Say it the right way.")
                            .font(.system(size: 24, weight: .light))
                            .foregroundStyle(.white)
                    }
                    Spacer(minLength: 8)
                    MemoryCloseButton { dismiss() }
                }
                HStack(spacing: 8) {
                    MemoryKindChip(kind: item.kind)
                    Text(MemoryDates.meta(for: item))
                        .font(.caption)
                        .foregroundStyle(.white.opacity(0.45))
                        .lineLimit(1)
                }
                TextEditor(text: $text)
                    .scrollContentBackground(.hidden)
                    .font(.body)
                    .foregroundStyle(.white)
                    .padding(10)
                    .frame(minHeight: 160)
                    .holoGlass(16, tint: .holoLilac)
                    .disabled(saving)
                if let failure {
                    Label(failure, systemImage: "exclamationmark.triangle.fill")
                        .font(.footnote)
                        .foregroundStyle(Color.orbitWarm)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Button {
                    save()
                } label: {
                    HStack(spacing: 8) {
                        if saving { ProgressView().tint(.black) }
                        Text(saving ? "Saving…" : "Save correction")
                            .font(.headline)
                    }
                    .foregroundStyle(.black)
                    .frame(maxWidth: .infinity, minHeight: 50)
                    .background(fill, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                }
                .buttonStyle(PressScale())
                .disabled(!canSave)
                Spacer(minLength: 0)
            }
            .padding(20)
        }
        .preferredColorScheme(.dark)
        .presentationDragIndicator(.visible)
    }

    private func save() {
        let newText = trimmed
        guard !newText.isEmpty, !saving else { return }
        Haptics.tap()
        saving = true
        failure = nil
        let id = item.id
        Task { @MainActor in
            do {
                let ok = try await OrbitOS.memory("correct", id: id, text: newText)
                saving = false
                if ok {
                    SoundFX.shared.play(.done)
                    onSaved()
                    dismiss()
                } else {
                    SoundFX.shared.play(.error)
                    failure = "Rose's PC didn't accept the correction. Try again."
                }
            } catch {
                saving = false
                SoundFX.shared.play(.error)
                failure = OrbitOS.explain(error)
            }
        }
    }
}

// MARK: - Pieces

private struct MemoryRow: View {
    let item: MemoryItem

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(item.text)
                .font(.body)
                .foregroundStyle(.white.opacity(0.92))
                .fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 8) {
                MemoryKindChip(kind: item.kind)
                Text(MemoryDates.meta(for: item))
                    .font(.caption)
                    .foregroundStyle(.white.opacity(0.45))
                    .lineLimit(2)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

private struct MemoryKindChip: View {
    let kind: String

    var body: some View {
        let tint = MemoryKindStyle.tint(kind)
        Text(kind.uppercased())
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

private struct MemoryFilterChip: View {
    let title: String
    let count: Int?
    let tint: Color
    let selected: Bool
    let action: () -> Void

    var body: some View {
        let fill: Color = selected ? tint : tint.opacity(0.1)
        let ink: Color = selected ? .black : tint
        let edge: Color = tint.opacity(selected ? 0 : 0.4)
        let countText: String = count.map { String($0) } ?? "–"
        Button {
            action()
        } label: {
            HStack(spacing: 6) {
                Text(title.uppercased())
                    .font(.system(size: 11, weight: .heavy, design: .monospaced))
                    .tracking(1.4)
                Text(countText)
                    .font(.system(size: 11, weight: .medium, design: .monospaced))
                    .opacity(0.7)
            }
            .foregroundStyle(ink)
            .padding(.horizontal, 14)
            .frame(height: 34)
            .background(fill, in: Capsule())
            .overlay(Capsule().stroke(edge, lineWidth: 0.6))
            .padding(.vertical, 5)
            .contentShape(Rectangle())
        }
        .buttonStyle(PressScale())
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

private struct MemoryStatus: View {
    let spinner: Bool
    let title: String
    let detail: String?

    var body: some View {
        VStack(spacing: 12) {
            if spinner {
                ProgressView().tint(.holoLilac)
            } else {
                Image(systemName: "brain")
                    .font(.system(size: 30, weight: .light))
                    .foregroundStyle(Color.holoMagenta)
            }
            Text(title)
                .font(.headline)
                .foregroundStyle(.white.opacity(0.85))
                .multilineTextAlignment(.center)
            if let detail {
                Text(detail)
                    .font(.footnote)
                    .foregroundStyle(.white.opacity(0.5))
                    .multilineTextAlignment(.center)
            }
        }
        .padding(.horizontal, 32)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

private struct MemoryErrorCard: View {
    let message: String
    var actionTitle = "Retry"
    var action: (() -> Void)?

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Label(message, systemImage: "exclamationmark.triangle.fill")
                .font(.callout)
                .foregroundStyle(Color.orbitWarm)
                .fixedSize(horizontal: false, vertical: true)
            if let action {
                Button {
                    Haptics.tap()
                    action()
                } label: {
                    Text(actionTitle)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.black)
                        .padding(.horizontal, 20)
                        .frame(minHeight: 44)
                        .background(Color.orbitWarm, in: Capsule())
                }
                .buttonStyle(PressScale())
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(14)
        .holoGlass(16, tint: .orbitWarm)
    }
}

private struct MemoryCloseButton: View {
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

private enum MemoryKindStyle {
    static let teachable = ["fact", "preference", "project", "decision", "business"]

    static func tint(_ kind: String) -> Color {
        switch kind.lowercased() {
        case "fact": return .holoLilac
        case "preference": return .holoMagenta
        case "project": return .orbitGood
        case "decision": return .orbitWarm
        case "business": return .holoIce
        default: return Color.white.opacity(0.7)
        }
    }
}

private enum MemoryDates {
    static let isoDay: DateFormatter = {
        let f = DateFormatter()
        f.calendar = Calendar(identifier: .gregorian)
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd"
        return f
    }()

    static let shown: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "MMM d, yyyy"
        return f
    }()

    /// "2026-11-27T10:04:00" -> "Nov 27, 2026" (the raw text if it isn't a date).
    static func short(_ raw: String) -> String {
        let s = raw.trimmingCharacters(in: .whitespaces)
        guard s.count >= 10, let date = isoDay.date(from: String(s.prefix(10))) else { return s }
        return shown.string(from: date)
    }

    /// Source and dates for the caption under a memory.
    static func meta(for item: MemoryItem) -> String {
        var parts: [String] = []
        if !item.source.isEmpty { parts.append(item.source) }
        let made = short(item.created)
        if !made.isEmpty { parts.append("Saved \(made)") }
        let changed = short(item.updated)
        if !changed.isEmpty && changed != made { parts.append("Updated \(changed)") }
        if item.uses > 0 { parts.append(item.uses == 1 ? "Used once" : "Used \(item.uses)×") }
        return parts.joined(separator: " · ")
    }
}
