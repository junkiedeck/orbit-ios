import SwiftUI

// ORBIT 3.0 #16 Shape-shifter: "make ORBIT red and gold". Rose's PC renders Home's world again in the colours you
// name (Blender, about 10 minutes, free) and ORBIT puts the new look on by itself, no reinstall (Shell/ChromeSkin.swift).

@MainActor
final class LooksModel: ObservableObject {
    struct Look: Identifiable, Equatable {
        let id: String
        let name: String
        let accent: String
    }

    @Published var looks: [Look] = []
    @Published var current: String? = nil
    @Published var rendering: String? = nil
    @Published var problem: String? = nil
    @Published var note: String? = nil
    @Published var busy = false
    @Published var loaded = false

    func load() async {
        do {
            apply(try await RoseAPI.json("/api/orbit/skin", timeout: 12))
        } catch {
            problem = (error as? LocalizedError)?.errorDescription ?? "Couldn't reach Rose's PC."
        }
        loaded = true
    }

    func send(_ body: [String: Any]) async {
        busy = true
        defer { busy = false }
        do {
            let j = try await RoseAPI.json("/api/orbit/skin", body: body, timeout: 15)
            if (j["ok"] as? Bool) != true {
                problem = EarsAPI.str(j["error"]).isEmpty ? "Rose's PC said no." : EarsAPI.str(j["error"])
                return
            }
            apply(j)
            note = j["note"] as? String
            Haptics.select()
            if (body["op"] as? String) != "make" { await ChromeLooks.shared.sync() }    // wear it now
        } catch {
            problem = (error as? LocalizedError)?.errorDescription ?? "Couldn't reach Rose's PC."
        }
    }

    private func apply(_ j: [String: Any]) {
        problem = nil
        looks = (j["looks"] as? [[String: Any]] ?? []).compactMap { (d: [String: Any]) -> Look? in
            guard let id = d["id"] as? String, let name = d["name"] as? String else { return nil }
            return Look(id: id, name: name, accent: d["accent"] as? String ?? "#9FC7FF")
        }
        current = (j["current"] as? [String: Any])?["id"] as? String
        if let r = j["rendering"] as? [String: Any], let name = r["name"] as? String {
            let done = Int(EarsAPI.num(r["done"]))
            let of = Int(EarsAPI.num(r["of"]))
            let left = Int(EarsAPI.num(r["minutes_left"]))
            rendering = "Rendering \(name): \(done) of \(of) frames" + (left > 0 ? ", about \(left) min left." : ".")
        } else {
            rendering = nil
        }
        let e = EarsAPI.str(j["error"])
        if !e.isEmpty { problem = e }
    }
}

struct LooksView: View {
    @Environment(\.dismiss) private var dismiss
    @StateObject private var model = LooksModel()
    @State private var words = ""

    private static let ideas: [String] = ["Red and gold", "Emerald and silver", "Purple and pink", "Teal and copper",
                                          "Amber and white"]

    var body: some View {
        ZStack {
            EarsBackdrop()
            ScrollView(.vertical, showsIndicators: false) {
                VStack(alignment: .leading, spacing: 16) {
                    EarsHeader(caps: "Shape-shifter", title: "ORBIT's look") { dismiss() }
                    statusCard
                    if let p = model.problem { EarsNote(text: p, warn: true) }
                    if let n = model.note { EarsNote(text: n) }
                    makeCard
                    ChromeCaps("Looks")
                    ForEach(model.looks) { l in lookRow(l) }
                    originalRow
                    Text("Rose's PC renders Home's world again in Blender in the colours you name: about 10 minutes, free, and nothing leaves the PC. ORBIT puts the new look on by itself, with no reinstall. You can also ask Rose: “make ORBIT red and gold.”")
                        .font(.system(size: 11.5))
                        .foregroundStyle(Color.chromeText3)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(.horizontal, 18)
                .padding(.bottom, 24)
            }
            .refreshable { await model.load() }
        }
        .preferredColorScheme(.dark)
        .task {
            await model.load()
            while !Task.isCancelled {                          // while the PC renders, check every 10 s
                try? await Task.sleep(for: .seconds(10))
                guard model.rendering != nil else { continue }
                await model.load()
                if model.rendering == nil, let c = model.current, c != ChromeSkin.current?.id {
                    await ChromeLooks.shared.sync()             // it just finished: put it on
                }
            }
        }
    }

    private var wearing: String {
        if let l = ChromeSkin.current { return "Wearing \(l.name)." }
        return model.loaded ? "Wearing the original look." : "Checking the PC…"
    }

    private var statusCard: some View {
        HStack(spacing: 14) {
            Circle()
                .fill(Color.chromeIce)
                .frame(width: 28, height: 28)
                .overlay(Circle().stroke(Color.white.opacity(0.25), lineWidth: 1))
            VStack(alignment: .leading, spacing: 4) {
                Text(wearing)
                    .font(.system(size: 15, weight: .medium))
                    .foregroundStyle(Color.chromeText)
                    .accessibilityIdentifier("looks.status")
                if let r = model.rendering {
                    Text(r)
                        .font(.system(size: 13))
                        .foregroundStyle(Color.chromeText2)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer(minLength: 0)
            if model.rendering != nil { ProgressView().tint(Color.chromeIce) }
        }
        .padding(14)
        .chromeGlass(radius: 16)
    }

    private var makeCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            ChromeCaps("New look")
            TextField("", text: $words, prompt: Text("red and gold").foregroundColor(Color.chromeText3))
                .font(.system(size: 16))
                .foregroundStyle(Color.chromeText)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .submitLabel(.go)
                .onSubmit { make(words) }
                .padding(.horizontal, 12)
                .frame(height: 42)
                .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color.white.opacity(0.06)))
                .accessibilityIdentifier("looks.words")
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(LooksView.ideas, id: \.self) { idea in
                        Button(idea) { words = idea }
                            .font(.system(size: 13))
                            .foregroundStyle(Color.chromeText2)
                            .padding(.horizontal, 12)
                            .frame(height: 30)
                            .background(Capsule().fill(Color.white.opacity(0.06)))
                    }
                }
            }
            ChromePill(title: model.busy ? "Asking the PC…" : "Make it", trailing: "paintpalette") { make(words) }
                .disabled(model.busy || model.rendering != nil || words.trimmingCharacters(in: .whitespaces).isEmpty)
                .accessibilityIdentifier("looks.make")
        }
        .padding(14)
        .chromeGlass(radius: 16)
    }

    private func lookRow(_ l: LooksModel.Look) -> some View {
        row(name: l.name, color: ChromeSkin.color(l.accent) ?? ChromeSkin.original,
            worn: ChromeSkin.current?.id == l.id) {
            Task { await model.send(["op": "use", "id": l.id]) }
        }
    }

    private var originalRow: some View {
        row(name: "The original", color: ChromeSkin.original, worn: ChromeSkin.current == nil) {
            Task { await model.send(["op": "reset"]) }
        }
    }

    private func row(name: String, color: Color, worn: Bool, wear: @escaping () -> Void) -> some View {
        HStack(spacing: 12) {
            Circle()
                .fill(color)
                .frame(width: 18, height: 18)
            Text(name)
                .font(.system(size: 15))
                .foregroundStyle(Color.chromeText)
            Spacer(minLength: 0)
            if worn {
                Text("Wearing")
                    .font(.system(size: 13))
                    .foregroundStyle(Color.chromeText3)
            } else {
                ChromePill(title: "Wear", trailing: nil, height: 32, fontSize: 13, action: wear)
                    .frame(width: 92)
                    .disabled(model.busy)
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .chromeGlass(radius: 12)
    }

    private func make(_ text: String) {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty, !model.busy else { return }
        Task { await model.send(["op": "make", "text": t]) }
    }
}
