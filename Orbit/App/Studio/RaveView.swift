import AVKit
import SwiftUI
import UIKit

// ORBIT 3.0 phase 5, #36 Rave: a QR card for a business. Their customers scan it, tick a permission box and film a
// 15-second review on their own phone (the page lives on Rose's PC at /r/<link>), and the PC trims and captions it
// (jarvisx/orbit_rave.py). The owner says yes or no to each clip on their own link, which you send them yourself if
// you choose to; a clip goes on their website only when you publish it here, after a confirm.

struct RaveLink: Identifiable {
    let token: String
    let business: String
    let slug: String
    let path: String
    var id: String { token }
}

struct Rave: Identifiable {
    let id: String
    let business: String
    let name: String
    let status: String
    let note: String
    let seconds: Double
    let transcript: String
    let sitePath: String
    let ownerPath: String
    let created: Double

    init(_ d: [String: Any]) {
        id = EarsAPI.str(d["id"])
        business = EarsAPI.str(d["business"])
        name = EarsAPI.str(d["name"])
        status = EarsAPI.str(d["status"])
        note = EarsAPI.str(d["note"])
        seconds = EarsAPI.num(d["seconds"])
        transcript = EarsAPI.str(d["transcript"])
        sitePath = EarsAPI.str(d["path"])
        ownerPath = EarsAPI.str(d["owner_path"])
        created = EarsAPI.num(d["created"])
    }

    var made: Bool { ["ready", "approved", "rejected", "published"].contains(status) }

    var label: String {
        switch status {
        case "processing": return "Making the clip"
        case "ready": return "Waiting for the owner"
        case "approved": return "Owner said yes"
        case "rejected": return "Owner said no"
        case "published": return "On their site"
        case "failed": return "Didn't work"
        default: return status
        }
    }

    var tint: Color {
        switch status {
        case "approved", "published": return .chromeOnline
        case "rejected", "failed": return .chromeWarm
        default: return .chromeIce
        }
    }
}

enum RaveAPI {
    static func get() async throws -> (links: [RaveLink], raves: [Rave]) {
        let d = try await EarsAPI.call("/api/orbit/rave", timeout: 20)
        let links = ((d["links"] as? [[String: Any]]) ?? []).map {
            RaveLink(token: EarsAPI.str($0["token"]), business: EarsAPI.str($0["business"]),
                     slug: EarsAPI.str($0["slug"]), path: EarsAPI.str($0["path"]))
        }
        return (links, ((d["raves"] as? [[String: Any]]) ?? []).map { Rave($0) })
    }

    @discardableResult
    static func op(_ body: [String: Any]) async throws -> [String: Any] {
        try await EarsAPI.call("/api/orbit/rave", body: body, timeout: 30)
    }

    /// rave.mp4 or poster.jpg, with this phone's key.
    static func file(_ id: String, _ f: String) async throws -> Data {
        try await RoseAPI.data("/api/orbit/rave/file?id=\(id)&f=\(f)", timeout: 60)
    }
}

final class RaveModel: ObservableObject {
    @Published private(set) var links: [RaveLink] = []
    @Published private(set) var raves: [Rave] = []
    @Published private(set) var posters: [String: UIImage] = [:]
    @Published private(set) var clips: [String: URL] = [:]
    @Published private(set) var loading = false
    @Published private(set) var busy = false
    @Published var problem: String?
    @Published var notice: String?

    private var polling = false
    private var alive = true

    func load() {
        alive = true
        loading = true
        Task { [weak self] in
            do {
                let r = try await RaveAPI.get()
                await MainActor.run {
                    guard let self else { return }
                    self.links = r.links
                    self.raves = r.raves
                    self.loading = false
                    self.problem = nil
                    for v in r.raves where v.made && self.posters[v.id] == nil { self.poster(v.id) }
                    if r.raves.contains(where: { $0.status == "processing" }) { self.poll() }
                }
            } catch {
                let why = EarsAPI.message(error)
                await MainActor.run {
                    self?.loading = false
                    self?.problem = why
                }
            }
        }
    }

    func leave() {
        alive = false
    }

    /// A clip still being made: look again in a few seconds.
    private func poll() {
        guard !polling, alive else { return }
        polling = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 4) { [weak self] in
            guard let self else { return }
            self.polling = false
            if self.alive { self.load() }
        }
    }

    private func poster(_ id: String) {
        Task { [weak self] in
            guard let d = try? await RaveAPI.file(id, "poster.jpg"),
                  let img = UIImage(data: d)?.preparingThumbnail(of: CGSize(width: 180, height: 320)) else { return }
            await MainActor.run { self?.posters[id] = img }
        }
    }

    /// The finished clip to a temp file: it plays here, and the share sheet can save or send it.
    func clip(_ id: String) {
        guard clips[id] == nil else { return }
        Task { [weak self] in
            do {
                let d = try await RaveAPI.file(id, "rave.mp4")
                let url = FileManager.default.temporaryDirectory.appendingPathComponent("rave-\(id).mp4")
                try d.write(to: url, options: .atomic)
                await MainActor.run { self?.clips[id] = url }
            } catch {
                await MainActor.run { self?.problem = "That clip didn't download. Try again." }
            }
        }
    }

    private func run(_ note: String, _ body: [String: Any]) {
        busy = true
        problem = nil
        Task { [weak self] in
            do {
                try await RaveAPI.op(body)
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

    func newLink(business: String, slug: String) {
        let b = business.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !b.isEmpty else { return }
        run("The QR link for \(b) is ready.", ["op": "link", "business": b,
                                                "slug": slug.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()])
    }

    func setSite(_ l: RaveLink, slug: String) {
        run("Saved. Clips for \(l.business) go on that site.",
            ["op": "site", "token": l.token, "slug": slug.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()])
    }

    func stop(_ l: RaveLink) {
        run("The QR link for \(l.business) is off.", ["op": "stop", "token": l.token])
    }

    /// Only ever called after the confirm on screen.
    func publish(_ r: Rave) {
        run("It's on their site.", ["op": "publish", "id": r.id, "confirm": true])
    }

    func unpublish(_ r: Rave) {
        run("Taken off their site.", ["op": "unpublish", "id": r.id])
    }

    func delete(_ r: Rave) {
        run("Deleted.", ["op": "delete", "id": r.id])
        if let u = clips[r.id] { try? FileManager.default.removeItem(at: u) }
        clips[r.id] = nil
        posters[r.id] = nil
    }
}

// MARK: - The screen

struct RaveView: View {
    @Environment(\.dismiss) private var dismiss
    @StateObject private var model = RaveModel()
    @State private var askNew = false
    @State private var newBusiness = ""
    @State private var newSite = ""
    @State private var siteFor: RaveLink?
    @State private var siteText = ""
    @State private var qrFor: RaveLink?
    @State private var open: Rave?

    var body: some View {
        ZStack {
            EarsBackdrop()
            ScrollView(.vertical, showsIndicators: false) {
                VStack(alignment: .leading, spacing: 14) {
                    EarsHeader(caps: "Rave", title: "Video reviews") {
                        model.leave()
                        dismiss()
                    }
                    EarsNote(text: "A QR card for a business: happy customers film a 15-second review on their own phone, "
                             + "with a permission box. The owner says yes or no on their own link, and a clip goes on their "
                             + "site only when you publish it.")
                    if let n = model.notice { EarsNote(text: n) }
                    if let p = model.problem { EarsNote(text: p, warn: true) }
                    linksSection
                    ravesSection
                }
                .padding(.horizontal, 18)
                .padding(.bottom, 30)
            }
            .refreshable { model.load() }
        }
        .preferredColorScheme(.dark)
        .onAppear { model.load() }
        .onDisappear { model.leave() }
        .alert("New Rave link", isPresented: $askNew) {
            TextField("Business", text: $newBusiness)
            TextField("Their ORBIT site name (optional)", text: $newSite)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled(true)
            Button("Make the link") { model.newLink(business: newBusiness, slug: newSite) }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("The site name is the end of their ORBIT site's address (oak-street-tire). Clips go there when you publish them.")
        }
        .alert("Their site", isPresented: Binding(get: { siteFor != nil }, set: { if !$0 { siteFor = nil } })) {
            TextField("oak-street-tire", text: $siteText)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled(true)
            Button("Save") {
                if let l = siteFor { model.setSite(l, slug: siteText) }
                siteFor = nil
            }
            Button("Cancel", role: .cancel) { siteFor = nil }
        } message: {
            Text("The end of their ORBIT site's address. Published clips go on that site.")
        }
        .sheet(item: $qrFor) { l in RaveQRSheet(link: l) }
        .fullScreenCover(item: $open, onDismiss: { model.load() }) { r in RaveDetail(model: model, rave: r) }
    }

    private var linksSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            ChromeCaps("QR links")
            ForEach(model.links) { l in linkRow(l) }
            ChromePill(title: "New Rave link", trailing: "qrcode", height: 36, fontSize: 13) {
                newBusiness = ""
                newSite = ""
                askNew = true
            }
        }
    }

    private func linkRow(_ l: RaveLink) -> some View {
        HStack(spacing: 8) {
            VStack(alignment: .leading, spacing: 3) {
                Text(l.business)
                    .font(.system(size: 15, weight: .medium))
                    .foregroundStyle(Color.chromeText)
                    .lineLimit(1)
                Button {
                    siteText = l.slug
                    siteFor = l
                } label: {
                    Text(l.slug.isEmpty ? "No site yet: set it" : "Site: " + l.slug)
                        .font(.system(size: 12))
                        .foregroundStyle(l.slug.isEmpty ? Color.chromeWarm : Color.chromeText3)
                }
                .buttonStyle(.plain)
            }
            Spacer()
            Button {
                Haptics.tap()
                qrFor = l
            } label: {
                Image(systemName: "qrcode").foregroundStyle(Color.chromeIce).frame(width: 40, height: 40)
            }
            .accessibilityLabel("Show the QR code")
            if let u = StudioAPI.url(l.path) {
                ShareLink(item: u) {
                    Image(systemName: "square.and.arrow.up").foregroundStyle(Color.chromeIce).frame(width: 40, height: 40)
                }
                .accessibilityLabel("Share the review link")
            }
            Button {
                model.stop(l)
            } label: {
                Image(systemName: "xmark.circle").foregroundStyle(Color.chromeWarm).frame(width: 40, height: 40)
            }
            .accessibilityLabel("Turn the link off")
        }
        .padding(12)
        .chromeGlass(radius: 16)
    }

    @ViewBuilder private var ravesSection: some View {
        if !model.raves.isEmpty {
            ChromeCaps("Reviews")
            ForEach(model.raves) { r in raveRow(r) }
        } else if model.loading {
            ProgressView().tint(Color.chromeIce)
        } else if !model.links.isEmpty {
            Text("No reviews yet. Put the QR card by their till.")
                .font(.system(size: 13))
                .foregroundStyle(Color.chromeText2)
        }
    }

    private func raveRow(_ r: Rave) -> some View {
        Button {
            Haptics.tap()
            open = r
        } label: {
            HStack(spacing: 12) {
                ZStack {
                    Color.white.opacity(0.08)
                    if let img = model.posters[r.id] {
                        Image(uiImage: img).resizable().scaledToFill()
                    } else {
                        Image(systemName: r.status == "processing" ? "hourglass" : "video")
                            .foregroundStyle(Color.chromeText2)
                    }
                }
                .frame(width: 48, height: 72)
                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                VStack(alignment: .leading, spacing: 4) {
                    Text(r.name.isEmpty ? r.business : r.name + " · " + r.business)
                        .font(.system(size: 15, weight: .medium))
                        .foregroundStyle(Color.chromeText)
                        .lineLimit(1)
                    if !r.transcript.isEmpty {
                        Text("“" + r.transcript + "”")
                            .font(.system(size: 12.5))
                            .foregroundStyle(Color.chromeText2)
                            .lineLimit(2)
                    }
                    Text(r.label)
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(r.tint)
                }
                Spacer(minLength: 0)
            }
            .padding(12)
            .chromeGlass(radius: 16)
        }
        .buttonStyle(ChromePress())
    }
}

/// The QR code to print or show at the counter.
private struct RaveQRSheet: View {
    let link: RaveLink

    var body: some View {
        let text = StudioAPI.url(link.path)?.absoluteString ?? ""
        let qr = PitchQR.image(text)
        return VStack(spacing: 16) {
            Text(link.business)
                .font(.system(size: 22, weight: .semibold))
                .foregroundStyle(Color.chromeText)
            if text.isEmpty {
                EarsNote(text: "Pair this phone with Rose's PC first: the link lives there.", warn: true)
            } else if let qr {
                Image(uiImage: qr)
                    .interpolation(.none)
                    .resizable()
                    .scaledToFit()
                    .frame(maxWidth: 260)
                    .padding(14)
                    .background(Color.white, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                    .accessibilityLabel("QR code for the review page")
            }
            Text("Loved it? Scan to leave a 15-second video review.")
                .font(.system(size: 15))
                .foregroundStyle(Color.chromeText2)
                .multilineTextAlignment(.center)
            if let qr, !text.isEmpty {
                let img = Image(uiImage: qr)
                ShareLink(item: img, preview: SharePreview(link.business + " review QR", image: img)) {
                    Label("Save or print the QR", systemImage: "square.and.arrow.up")
                        .font(.system(size: 15, weight: .medium))
                        .foregroundStyle(Color.chromeIce)
                }
            }
            Spacer()
        }
        .padding(24)
        .presentationDetents([.large])
        .preferredColorScheme(.dark)
    }
}

/// One review: the clip, what they said, the owner's answer, and publish (with a confirm).
private struct RaveDetail: View {
    @ObservedObject var model: RaveModel
    let rave: Rave
    @Environment(\.dismiss) private var dismiss
    @State private var confirmPublish = false
    @State private var confirmDelete = false

    private var now: Rave { model.raves.first { $0.id == rave.id } ?? rave }

    var body: some View {
        let r = now
        return ZStack {
            EarsBackdrop()
            ScrollView(.vertical, showsIndicators: false) {
                VStack(alignment: .leading, spacing: 14) {
                    EarsHeader(caps: r.business, title: r.name.isEmpty ? "A review" : r.name) { dismiss() }
                    if let p = model.problem { EarsNote(text: p, warn: true) }
                    if let n = model.notice { EarsNote(text: n) }
                    Text(r.label + (r.note.isEmpty ? "" : ". " + r.note))
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(r.tint)
                    if r.made {
                        if let u = model.clips[r.id] {
                            StudioVideo(url: u)
                                .frame(height: 460)
                                .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
                            ShareLink(item: u) {
                                Label("Save or send the clip", systemImage: "square.and.arrow.up")
                                    .font(.system(size: 14, weight: .medium))
                                    .foregroundStyle(Color.chromeIce)
                            }
                        } else {
                            ProgressView().tint(Color.chromeIce)
                        }
                    }
                    if !r.transcript.isEmpty {
                        Text("“" + r.transcript + "”")
                            .font(.system(size: 16))
                            .foregroundStyle(Color.chromeText)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    ownerBox(r)
                    actions(r)
                }
                .padding(.horizontal, 18)
                .padding(.bottom, 30)
            }
        }
        .preferredColorScheme(.dark)
        .onAppear { if rave.made { model.clip(rave.id) } }
        .confirmationDialog("Put this clip on their website?", isPresented: $confirmPublish, titleVisibility: .visible) {
            Button("Yes, publish it") { model.publish(now) }
            Button("Not yet", role: .cancel) {}
        } message: {
            Text("Anyone visiting their site will see it, with this customer's first name. You can take it down any time.")
        }
        .confirmationDialog("Delete this review?", isPresented: $confirmDelete, titleVisibility: .visible) {
            Button("Delete it", role: .destructive) {
                model.delete(now)
                dismiss()
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("The clip goes, and it comes off their site if it's there.")
        }
    }

    /// The owner's yes-or-no link. Sending it to them is your call: copy it or share it yourself.
    @ViewBuilder private func ownerBox(_ r: Rave) -> some View {
        if r.status == "ready", let u = StudioAPI.url(r.ownerPath), !r.ownerPath.isEmpty {
            VStack(alignment: .leading, spacing: 8) {
                ChromeCaps("The owner's answer")
                Text("Send the owner this link if you want their OK: they watch it and tap Yes or No.")
                    .font(.system(size: 13))
                    .foregroundStyle(Color.chromeText2)
                    .fixedSize(horizontal: false, vertical: true)
                HStack(spacing: 10) {
                    ChromePill(title: "Copy the link", trailing: "doc.on.doc", height: 34, fontSize: 13) {
                        UIPasteboard.general.string = u.absoluteString
                        Haptics.tap()
                        model.notice = "Owner's link copied."
                    }
                    ShareLink(item: u) {
                        Label("Send it", systemImage: "square.and.arrow.up")
                            .font(.system(size: 14, weight: .medium))
                            .foregroundStyle(Color.chromeIce)
                    }
                }
            }
            .padding(12)
            .chromeGlass(radius: 16)
        }
    }

    @ViewBuilder private func actions(_ r: Rave) -> some View {
        if r.status == "approved" {
            EarsButton(title: "Put it on their site…", icon: "globe") { confirmPublish = true }
                .disabled(model.busy)
        }
        if r.status == "published" {
            if !r.sitePath.isEmpty, let u = StudioAPI.url(r.sitePath) {
                Link(destination: u) {
                    Text("See it on their site")
                        .font(.system(size: 14, weight: .medium))
                        .foregroundStyle(Color.chromeIce)
                }
            }
            ChromePill(title: "Take it off their site", trailing: "eye.slash", height: 34, fontSize: 13) {
                model.unpublish(r)
            }
            .disabled(model.busy)
        }
        ChromePill(title: "Delete", trailing: "trash", height: 34, fontSize: 13) { confirmDelete = true }
            .padding(.top, 8)
    }
}
