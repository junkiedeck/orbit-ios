import AVKit
import SwiftUI
import UIKit

// ORBIT 3.0 phase 3, Studio: one job. While Rose's PC works it shows her progress; then the page (a signed, private
// preview), the videos and photos, the fixes you can make (a misread price, a product to drop), and Publish, which
// always asks first. Videos are saved or sent from the share sheet; a client's own accounts need their OK per post.

final class StudioJobModel: ObservableObject {
    @Published private(set) var job: StudioJob?
    @Published private(set) var preview = ""
    @Published private(set) var busy = false
    @Published var problem: String?
    @Published var notice: String?
    @Published var shared: [String: URL] = [:]
    @Published private(set) var tours: [StudioJob] = []      // finished 3D Captures a listing can link

    let id: String
    private var polling = false
    private var alive = true

    init(id: String) {
        self.id = id
    }

    func load() {
        alive = true
        Task { [weak self] in
            guard let self else { return }
            do {
                let r = try await StudioAPI.job(self.id)
                let job = r.job
                let preview = r.preview
                await MainActor.run {
                    self.job = job
                    self.preview = preview
                    self.problem = nil
                    if job.working { self.poll() }
                }
            } catch {
                let why = EarsAPI.message(error)
                await MainActor.run { self.problem = why }
            }
        }
    }

    func leave() {
        alive = false
    }

    private func poll() {
        guard !polling, alive else { return }
        polling = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 2) { [weak self] in
            guard let self else { return }
            self.polling = false
            if self.alive { self.load() }
        }
    }

    func url(_ name: String) -> URL? {
        StudioAPI.url(preview.isEmpty ? "" : preview + name)
    }

    var publicURL: URL? {
        guard let j = job, !j.publicPath.isEmpty else { return nil }
        let full = EarsAPI.str(j.raw["url"])
        return full.isEmpty ? StudioAPI.url(j.publicPath) : URL(string: full)
    }

    private func run(_ note: String, _ work: @escaping () async throws -> Void) {
        busy = true
        problem = nil
        Task { [weak self] in
            do {
                try await work()
                await MainActor.run {
                    self?.busy = false
                    self?.notice = note
                    self?.load()
                }
            } catch {
                let why = EarsAPI.message(error)
                await MainActor.run {
                    self?.busy = false
                    self?.problem = why
                }
            }
        }
    }

    func publish(emailOwner: Bool) {
        let id = self.id
        run("It's live.") { _ = try await StudioAPI.publish(id, emailOwner: emailOwner) }
    }

    func unpublish() {
        let id = self.id
        run("Taken down. The page is private again.") { try await StudioAPI.unpublish(id) }
    }

    func remake() {
        let id = self.id
        run("Making it again.") { try await StudioAPI.make(id) }
    }

    func edit(_ data: [String: Any], note: String) {
        let id = self.id
        run(note) { try await StudioAPI.edit(id, data) }
    }

    func delete(_ done: @escaping () -> Void) {
        let id = self.id
        busy = true
        Task { [weak self] in
            do {
                try await StudioAPI.delete(id)
                await MainActor.run { done() }
            } catch {
                let why = EarsAPI.message(error)
                await MainActor.run {
                    self?.busy = false
                    self?.problem = why
                }
            }
        }
    }

    /// A video or photo to a temp file, so the share sheet can save it or send it; `then` runs once it's here.
    func fetch(_ name: String, then: ((URL) -> Void)? = nil) {
        guard let src = url(name) else { return }
        busy = true
        Task { [weak self] in
            do {
                let (tmp, _) = try await URLSession.shared.download(from: src)
                let dest = FileManager.default.temporaryDirectory.appendingPathComponent(name)
                try? FileManager.default.removeItem(at: dest)
                try FileManager.default.moveItem(at: tmp, to: dest)
                await MainActor.run {
                    self?.busy = false
                    self?.shared[name] = dest
                    then?(dest)
                }
            } catch {
                await MainActor.run {
                    self?.busy = false
                    self?.problem = "That file didn't download. Try again."
                }
            }
        }
    }

    /// The 3D Captures that are made, for a listing's 3D tour.
    func loadTours() {
        Task { [weak self] in
            guard let list = try? await StudioAPI.jobs().jobs else { return }
            let ready = list.filter { $0.kind == .capture && $0.ready }
            await MainActor.run { self?.tours = ready }
        }
    }
}

struct StudioJobView: View {
    @Environment(\.dismiss) private var dismiss
    @StateObject private var model: StudioJobModel
    @State private var confirmPublish = false
    @State private var emailOwner = false
    @State private var confirmDelete = false
    @State private var fullPage = false
    @State private var showMode = false
    @State private var products: [[String: Any]] = []
    @State private var price = ""

    init(id: String) {
        _model = StateObject(wrappedValue: StudioJobModel(id: id))
    }

    var body: some View {
        ZStack {
            EarsBackdrop()
            ScrollView(.vertical, showsIndicators: false) {
                VStack(alignment: .leading, spacing: 14) {
                    EarsHeader(caps: model.job?.made ?? "Studio", title: model.job?.title ?? "Loading…") { close() }
                    if let n = model.notice { EarsNote(text: n) }
                    if let p = model.problem { EarsNote(text: p, warn: true) }
                    if let j = model.job { content(j) } else { ProgressView().tint(Color.chromeIce) }
                }
                .padding(.horizontal, 18)
                .padding(.bottom, 30)
            }
        }
        .preferredColorScheme(.dark)
        .onAppear { model.load() }
        .onDisappear { model.leave() }
        .sheet(isPresented: $confirmPublish) { publishSheet }
        .confirmationDialog("Delete this job?", isPresented: $confirmDelete, titleVisibility: .visible) {
            Button("Delete it", role: .destructive) { model.delete { dismiss() } }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Its photos, videos and page go, and a live page comes down.")
        }
        .fullScreenCover(isPresented: $fullPage) {
            ZStack(alignment: .topTrailing) {
                if let u = model.publicURL ?? model.url("page.html") {
                    PitchWeb(url: u).ignoresSafeArea()
                }
                Button {
                    fullPage = false
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 30))
                        .foregroundStyle(Color.white.opacity(0.85))
                        .padding(18)
                }
                .accessibilityLabel("Close")
            }
        }
        .fullScreenCover(isPresented: $showMode) {
            if let j = model.job {
                PitchView(biz: biz(j), siteURL: model.publicURL ?? model.url("page.html"))
            }
        }
    }

    @ViewBuilder private func content(_ j: StudioJob) -> some View {
        if j.working {
            HStack(spacing: 10) {
                ProgressView().tint(Color.chromeIce)
                Text(j.note.isEmpty ? "Rose's PC is making it…" : j.note)
                    .font(.system(size: 15))
                    .foregroundStyle(Color.chromeText)
            }
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .chromeGlass(radius: 18)
        } else if j.failed {
            EarsNote(text: j.note, warn: true)
            EarsButton(title: "Try again", icon: "arrow.clockwise") { model.remake() }
        } else {
            if j.page != nil { pageCard(j) }
            ForEach(j.outputs.filter { $0.kind == "model" }) { o in modelCard(o, j) }
            if j.kind == .capture { captureFacts(j) }
            ForEach(j.outputs.filter { $0.kind == "video" }) { o in videoCard(o) }
            ForEach(j.outputs.filter { $0.kind == "image" }) { o in imageCard(o) }
            ForEach(j.outputs.filter { $0.kind == "page" && $0.name != "page.html" }) { o in extraPage(o) }
            if j.kind == .shelf { shelfEditor(j) }
            if j.kind == .lot { lotEditor(j) }
            ForEach(j.outputs.filter { $0.kind == "file" }) { o in fileCard(o) }
            if j.kind == .listing { listingEditor(j) }
            if j.actions > 0 {
                EarsNote(text: StudioJobView.pressNote(j.actions))
            }
        }
        if let s = j.raw["gallery"] as? String, !s.isEmpty, let u = StudioAPI.url(s) {
            Link(destination: u) {
                Text("Their Our Work gallery")
                    .font(.system(size: 14, weight: .medium))
                    .foregroundStyle(Color.chromeIce)
            }
        }
        ChromePill(title: "Delete", trailing: "trash", height: 34, fontSize: 13) { confirmDelete = true }
            .padding(.top, 8)
    }

    // MARK: the page

    private func pageCard(_ j: StudioJob) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            ChromeCaps(j.publicPath.isEmpty ? "Preview (private)" : "Live page")
            if let u = model.publicURL ?? model.url("page.html") {
                PitchWeb(url: u)
                    .frame(height: 460)
                    .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
            }
            HStack(spacing: 10) {
                ChromePill(title: "Full screen", trailing: "arrow.up.left.and.arrow.down.right", height: 34, fontSize: 13) {
                    fullPage = true
                }
                if j.kind == .tenmin || j.kind == .paper || j.kind == .shelf {
                    ChromePill(title: "Show Mode", trailing: "sparkles.tv", height: 34, fontSize: 13) { showMode = true }
                }
            }
            if let live = model.publicURL {
                liveRow(live)
                ChromePill(title: "Take it down", trailing: "eye.slash", height: 34, fontSize: 13) { model.unpublish() }
            } else {
                EarsButton(title: "Publish…", icon: "globe") {
                    emailOwner = false
                    confirmPublish = true
                }
                .disabled(model.busy)
            }
        }
    }

    private func liveRow(_ u: URL) -> some View {
        HStack(spacing: 10) {
            Text(u.absoluteString)
                .font(.system(size: 12, design: .monospaced))
                .foregroundStyle(Color.chromeOnline)
                .lineLimit(2)
                .textSelection(.enabled)
            Spacer()
            Button {
                UIPasteboard.general.string = u.absoluteString
                Haptics.tap()
                model.notice = "Link copied."
            } label: {
                Image(systemName: "doc.on.doc").foregroundStyle(Color.chromeIce).frame(width: 40, height: 40)
            }
            .accessibilityLabel("Copy the link")
            ShareLink(item: u) {
                Image(systemName: "square.and.arrow.up").foregroundStyle(Color.chromeIce).frame(width: 40, height: 40)
            }
            .accessibilityLabel("Share the link")
        }
        .padding(10)
        .chromeInset(radius: 14)
    }

    private var publishSheet: some View {
        let email = model.job?.email ?? ""
        let toggleLabel: String = "Also email " + email + " each time someone presses a button on it"
        return VStack(alignment: .leading, spacing: 16) {
            Text("Put this page on the internet?")
                .font(.system(size: 22, weight: .semibold))
                .foregroundStyle(Color.chromeText)
            Text("Anyone with the link can open it. You can take it down any time from here.")
                .font(.system(size: 15))
                .foregroundStyle(Color.chromeText2)
                .fixedSize(horizontal: false, vertical: true)
            if !email.isEmpty {
                Toggle(isOn: $emailOwner) {
                    Text(toggleLabel)
                        .font(.system(size: 14))
                        .foregroundStyle(Color.chromeText)
                }
                .tint(Color.chromeOnline)
            }
            EarsButton(title: "Yes, publish it", icon: "globe") {
                confirmPublish = false
                model.publish(emailOwner: emailOwner)
            }
            EarsButton(title: "Not yet", icon: "xmark", tint: Color.chromeWarm) { confirmPublish = false }
            Spacer()
        }
        .padding(22)
        .presentationDetents([.medium])
        .preferredColorScheme(.dark)
    }

    private func extraPage(_ o: StudioOutput) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            ChromeCaps(o.title)
            if let u = model.url(o.name) {
                Link(destination: u) {
                    Text("Open to print")
                        .font(.system(size: 14, weight: .medium))
                        .foregroundStyle(Color.chromeIce)
                }
            }
        }
    }

    // MARK: videos and photos

    private func videoCard(_ o: StudioOutput) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            ChromeCaps(o.title)
            if let u = model.url(o.name) {
                StudioVideo(url: u)
                    .frame(height: 420)
                    .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
            }
            shareRow(o)
        }
    }

    private func imageCard(_ o: StudioOutput) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            ChromeCaps(o.title)
            if let u = model.url(o.name) {
                AsyncImage(url: u) { img in
                    img.resizable().scaledToFit()
                } placeholder: {
                    ProgressView().tint(Color.chromeIce)
                }
                .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
            }
            shareRow(o)
        }
    }

    @ViewBuilder private func shareRow(_ o: StudioOutput) -> some View {
        if let file = model.shared[o.name] {
            ShareLink(item: file) {
                Label("Save or send", systemImage: "square.and.arrow.up")
                    .font(.system(size: 14, weight: .medium))
                    .foregroundStyle(Color.chromeIce)
            }
        } else {
            ChromePill(title: model.busy ? "Getting it…" : "Get it to save or send", trailing: "arrow.down.circle",
                       height: 34, fontSize: 13) { model.fetch(o.name) }
                .disabled(model.busy)
        }
    }

    // MARK: 3D (phase 5)

    /// The sign: AR Quick Look at real size, on their wall (or the sidewalk for an A-frame), and the file to send them.
    private func modelCard(_ o: StudioOutput, _ j: StudioJob) -> some View {
        let wall: Bool = (j.data["wall"] as? Bool) ?? true
        let how: String = wall ? "Opens in AR at its real size. Point the phone at their wall and it sticks there."
                               : "Opens in AR at its real size. Point the phone at the sidewalk and it stands there."
        return VStack(alignment: .leading, spacing: 8) {
            ChromeCaps(o.title)
            Text(how)
                .font(.system(size: 14))
                .foregroundStyle(Color.chromeText2)
                .fixedSize(horizontal: false, vertical: true)
            EarsButton(title: model.busy && model.shared[o.name] == nil ? "Getting it…" : "See it in AR", icon: "arkit") {
                if let f = model.shared[o.name] {
                    HoloQuickLook.show(f)
                } else {
                    model.fetch(o.name) { f in HoloQuickLook.show(f) }
                }
            }
            .disabled(model.busy)
            if let f = model.shared[o.name] {
                ShareLink(item: f) {
                    Label("Send the 3D sign (it opens in AR on their iPhone)", systemImage: "square.and.arrow.up")
                        .font(.system(size: 14, weight: .medium))
                        .foregroundStyle(Color.chromeIce)
                }
            }
        }
    }

    private func fileCard(_ o: StudioOutput) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            ChromeCaps(o.title)
            shareRow(o)
        }
    }

    private func captureFacts(_ j: StudioJob) -> some View {
        let frames = Int(EarsAPI.num(j.data["frames"]))
        let splats = Int(EarsAPI.num(j.data["splats"]))
        let mb = EarsAPI.num(j.data["mb"])
        let made: String = "Made from \(frames) frames: \(splats.formatted()) splats, "
            + String(format: "%.1f", mb) + " MB. Drag to spin it, pinch to zoom."
        return Text(made)
            .font(.system(size: 13))
            .foregroundStyle(Color.chromeText2)
            .fixedSize(horizontal: false, vertical: true)
    }

    /// The listing's price (the page updates) and its 3D tour: a finished 3D Capture of the house.
    private func listingEditor(_ j: StudioJob) -> some View {
        let now = EarsAPI.str(j.raw["price"])
        let tour = EarsAPI.str(j.raw["tour"])
        let linked = model.tours.first { $0.id == tour }
        return VStack(alignment: .leading, spacing: 10) {
            ChromeCaps("Price")
            HStack(spacing: 10) {
                TextField(now.isEmpty ? "$425,000" : now, text: $price)
                    .font(.system(size: 16))
                    .foregroundStyle(Color.chromeText)
                    .padding(10)
                    .chromeInset(radius: 12)
                ChromePill(title: "Save", trailing: "checkmark", height: 38, fontSize: 13) {
                    model.edit(["price": price], note: "Price saved. The listing page is updated.")
                }
                .disabled(price.trimmingCharacters(in: .whitespaces).isEmpty || model.busy)
            }
            ChromeCaps("3D tour")
            if !tour.isEmpty {
                HStack(spacing: 10) {
                    Text(linked.map { "Linked: " + $0.title } ?? "Linked to a 3D Capture.")
                        .font(.system(size: 14))
                        .foregroundStyle(Color.chromeText)
                    Spacer()
                    ChromePill(title: "Remove", trailing: "xmark", height: 34, fontSize: 13) {
                        model.edit(["tour": ""], note: "The 3D tour is off the listing.")
                    }
                    .disabled(model.busy)
                }
            } else if model.tours.isEmpty {
                Text("Walk through the house with 3D Capture; once it's made, link it here.")
                    .font(.system(size: 13))
                    .foregroundStyle(Color.chromeText2)
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                ForEach(model.tours.prefix(5)) { t in
                    ChromePill(title: "Link " + t.title, trailing: "link", height: 34, fontSize: 13) {
                        model.edit(["tour": t.id], note: "Linked. The button shows on the listing once that 3D Capture is published.")
                    }
                    .disabled(model.busy)
                }
            }
            Text("The tour button shows on the listing once its 3D Capture is published.")
                .font(.system(size: 12))
                .foregroundStyle(Color.chromeText3)
        }
        .onAppear { model.loadTours() }
    }

    // MARK: fixes before it goes out

    private func shelfEditor(_ j: StudioJob) -> some View {
        let list: [[String: Any]] = products.isEmpty ? ((j.data["products"] as? [[String: Any]]) ?? []) : products
        return VStack(alignment: .leading, spacing: 10) {
            ChromeCaps("Check the products (AI misreads some tags)")
            ForEach(Array(list.enumerated()), id: \.offset) { pair in
                productRow(pair.offset, pair.element, list)
            }
            if !list.isEmpty {
                EarsButton(title: "Save the list", icon: "checkmark") {
                    let fixes: [[String: Any]] = list.map { p -> [String: Any] in
                        let shown: Bool = (p["show"] as? Bool) ?? true
                        let row: [String: Any] = ["n": Int(EarsAPI.num(p["n"])), "name": EarsAPI.str(p["name"]),
                                                  "price": EarsAPI.str(p["price"]), "show": shown]
                        return row
                    }
                    model.edit(["products": fixes], note: "Saved. The page is updated.")
                    products = []
                }
            }
        }
    }

    private func productRow(_ i: Int, _ p: [String: Any], _ list: [[String: Any]]) -> some View {
        let show = p["show"] as? Bool ?? true
        let name = Binding<String>(get: { EarsAPI.str(self.current(list)[i]["name"]) },
                                   set: { v in self.update(list, i, "name", v) })
        let cost = Binding<String>(get: { EarsAPI.str(self.current(list)[i]["price"]) },
                                   set: { v in self.update(list, i, "price", v) })
        let label: String = show ? "Hide this product" : "Show this product"
        return HStack(spacing: 8) {
            Button {
                update(list, i, "show", !show)
            } label: {
                Image(systemName: show ? "checkmark.circle.fill" : "circle")
                    .foregroundStyle(show ? Color.chromeOnline : Color.chromeText3)
                    .frame(width: 32, height: 32)
            }
            .accessibilityLabel(label)
            TextField("Name", text: name)
                .font(.system(size: 14))
                .foregroundStyle(Color.chromeText)
            TextField("Price", text: cost)
                .font(.system(size: 14))
                .foregroundStyle(Color.chromeText)
                .frame(width: 74)
        }
        .padding(8)
        .chromeInset(radius: 12)
    }

    private func current(_ list: [[String: Any]]) -> [[String: Any]] {
        products.isEmpty ? list : products
    }

    private func update(_ list: [[String: Any]], _ i: Int, _ key: String, _ value: Any) {
        var all = current(list)
        guard i < all.count else { return }
        all[i][key] = value
        products = all
    }

    private func lotEditor(_ j: StudioJob) -> some View {
        let now = EarsAPI.str(j.raw["price"])
        return VStack(alignment: .leading, spacing: 8) {
            ChromeCaps("Price")
            HStack(spacing: 10) {
                TextField(now.isEmpty ? "$8,900" : now, text: $price)
                    .font(.system(size: 16))
                    .foregroundStyle(Color.chromeText)
                    .padding(10)
                    .chromeInset(radius: 12)
                ChromePill(title: "Save", trailing: "checkmark", height: 38, fontSize: 13) {
                    model.edit(["price": price], note: "Price saved. The listing is updated.")
                }
                .disabled(price.trimmingCharacters(in: .whitespaces).isEmpty)
            }
            if let vin = j.data["vin"] as? String, !vin.isEmpty {
                let ok: Bool = (j.data["vin_ok"] as? Bool) ?? false
                let said: String = ok ? "VIN \(vin) checks out; the specs came from NHTSA."
                                      : "VIN \(vin) didn't pass its check digit, so no specs."
                Text(said)
                    .font(.system(size: 12))
                    .foregroundStyle(ok ? Color.chromeText2 : Color.chromeWarm)
            }
        }
    }

    static func pressNote(_ n: Int) -> String {
        let presses: String = n == 1 ? "1 button press" : "\(n) button presses"
        return presses + " on the live page so far (each one came to your inbox)."
    }

    private func biz(_ j: StudioJob) -> Biz {
        Biz(name: j.business.isEmpty ? j.title : j.business, kind: EarsAPI.str(j.raw["trade"]), address: "",
            phone: EarsAPI.str(j.raw["phone"]), website: "", town: EarsAPI.str(j.raw["city"]), distance: -1,
            lat: nil, lon: nil)
    }

    private func close() {
        model.leave()
        dismiss()
    }
}

/// A video from the PC that plays in place.
struct StudioVideo: View {
    let url: URL
    @State private var player: AVPlayer?

    var body: some View {
        ZStack {
            Color.black
            if let p = player {
                VideoPlayer(player: p)
            }
        }
        .onAppear { if player == nil { player = AVPlayer(url: url) } }
        .onDisappear { player?.pause() }
    }
}
