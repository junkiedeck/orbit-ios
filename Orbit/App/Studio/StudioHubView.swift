import SwiftUI
import UIKit

// ORBIT 3.0 phase 3, Studio: the camera products in one place. Pick a product to shoot; jobs Rose's PC made (or is
// making) are listed under it; JobSnap crew links (a secret link a client's crew opens on their own phones) at the end.

struct StudioJobRef: Identifiable {
    let id: String
}

final class StudioHubModel: ObservableObject {
    @Published private(set) var jobs: [StudioJob] = []
    @Published private(set) var crews: [StudioCrew] = []
    @Published private(set) var loading = false
    @Published var problem: String?
    @Published var notice: String?

    func load() {
        loading = true
        Task { [weak self] in
            do {
                let r = try await StudioAPI.jobs()
                let jobs = r.jobs
                let crews = r.crews
                await MainActor.run {
                    self?.jobs = jobs
                    self?.crews = crews
                    self?.loading = false
                    self?.problem = nil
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

    func newCrewLink(business: String) {
        let b = business.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !b.isEmpty else { return }
        Task { [weak self] in
            do {
                let path = try await StudioAPI.crewLink(business: b, phone: "", city: "")
                let link = StudioAPI.url(path)?.absoluteString ?? path
                await MainActor.run {
                    UIPasteboard.general.string = link
                    self?.notice = "Crew link for \(b) copied. Send it to their crew; it works for 60 days."
                    self?.load()
                }
            } catch {
                let why = EarsAPI.message(error)
                await MainActor.run { self?.problem = why }
            }
        }
    }

    func stop(_ c: StudioCrew) {
        Task { [weak self] in
            try? await StudioAPI.crewStop(c.path)
            await MainActor.run {
                self?.notice = "The crew link for \(c.business) is off."
                self?.load()
            }
        }
    }
}

struct StudioHubView: View {
    @Environment(\.dismiss) private var dismiss
    @StateObject private var hub = StudioHubModel()
    @State private var flow: StudioKind?
    @State private var open: StudioJobRef?
    @State private var made: String?
    @State private var askCrew = false
    @State private var rave = false
    @State private var crewBusiness = ""

    private static let columns = [GridItem(.flexible(), spacing: 12), GridItem(.flexible(), spacing: 12)]

    var body: some View {
        ZStack {
            EarsBackdrop()
            ScrollView(.vertical, showsIndicators: false) {
                VStack(alignment: .leading, spacing: 16) {
                    EarsHeader(caps: "Studio", title: "Camera products") { dismiss() }
                    EarsNote(text: "Shoot it here; Rose's PC makes the page or the videos. Nothing goes on the internet until you publish it.")
                    LazyVGrid(columns: StudioHubView.columns, spacing: 12) {
                        ForEach(StudioKind.allCases) { k in tile(k) }
                    }
                    raveEntry
                    if let n = hub.notice { EarsNote(text: n) }
                    if let p = hub.problem { EarsNote(text: p, warn: true) }
                    jobsList
                    crewSection
                }
                .padding(.horizontal, 18)
                .padding(.bottom, 24)
            }
            .refreshable { hub.load() }
        }
        .preferredColorScheme(.dark)
        .onAppear { hub.load() }
        .fullScreenCover(item: $flow, onDismiss: openMade) { k in
            StudioFlowView(kind: k) { id in made = id }
        }
        .fullScreenCover(item: $open, onDismiss: { hub.load() }) { ref in
            StudioJobView(id: ref.id)
        }
        .fullScreenCover(isPresented: $rave) { RaveView() }
        .alert("New crew link", isPresented: $askCrew) {
            TextField("Business", text: $crewBusiness)
            Button("Make the link") { hub.newCrewLink(business: crewBusiness) }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Their crew opens it on their own phones: before and after photos, lined up. You check each one before it goes on their site.")
        }
    }

    /// A shoot that was sent opens its job once the shoot screen has gone.
    private func openMade() {
        hub.load()
        guard let id = made else { return }
        made = nil
        open = StudioJobRef(id: id)
    }

    private func tile(_ k: StudioKind) -> some View {
        Button {
            Haptics.tap()
            flow = k
        } label: {
            VStack(alignment: .leading, spacing: 8) {
                Image(systemName: k.icon)
                    .font(.system(size: 22, weight: .regular))
                    .foregroundStyle(Color.chromeIce)
                Text(k.title)
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(Color.chromeText)
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                Text(k.pitch)
                    .font(.system(size: 11.5))
                    .foregroundStyle(Color.chromeText2)
                    .lineLimit(3)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
            }
            .padding(14)
            .frame(maxWidth: .infinity, minHeight: 150, alignment: .topLeading)
            .chromeGlass(radius: 20)
        }
        .buttonStyle(ChromePress())
        .accessibilityIdentifier("studio.kind." + k.rawValue)
    }

    /// #36 Rave: QR links and the customers' video reviews.
    private var raveEntry: some View {
        Button {
            Haptics.tap()
            rave = true
        } label: {
            HStack(spacing: 12) {
                Image(systemName: "star.bubble")
                    .font(.system(size: 20))
                    .foregroundStyle(Color.chromeIce)
                    .frame(width: 30)
                VStack(alignment: .leading, spacing: 3) {
                    Text("Rave video reviews")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(Color.chromeText)
                    Text("A QR card: customers film a 15-second review, the owner says yes, you publish.")
                        .font(.system(size: 12))
                        .foregroundStyle(Color.chromeText2)
                        .lineLimit(2)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
                Image(systemName: "chevron.right")
                    .foregroundStyle(Color.chromeText3)
            }
            .padding(14)
            .chromeGlass(radius: 18)
        }
        .buttonStyle(ChromePress())
        .accessibilityIdentifier("studio.rave")
    }

    @ViewBuilder private var jobsList: some View {
        if !hub.jobs.isEmpty {
            ChromeCaps("Made by Rose's PC")
            ForEach(hub.jobs) { j in row(j) }
        } else if hub.loading {
            ProgressView().tint(Color.chromeIce)
        }
    }

    private func row(_ j: StudioJob) -> some View {
        let state: String = j.working ? "Making" : (j.failed ? "Didn't work" : (j.publicPath.isEmpty ? "Ready" : "Live"))
        let tint: Color = j.failed ? Color.chromeWarm : (j.publicPath.isEmpty ? Color.chromeIce : Color.chromeOnline)
        let when = Date(timeIntervalSince1970: j.created).formatted(date: .abbreviated, time: .shortened)
        return Button {
            Haptics.tap()
            open = StudioJobRef(id: j.id)
        } label: {
            HStack(spacing: 12) {
                Image(systemName: j.kind?.icon ?? "camera")
                    .font(.system(size: 18))
                    .foregroundStyle(Color.chromeIce)
                    .frame(width: 30)
                VStack(alignment: .leading, spacing: 3) {
                    Text(j.title)
                        .font(.system(size: 15, weight: .medium))
                        .foregroundStyle(Color.chromeText)
                        .lineLimit(1)
                    Text(j.made + " · " + when)
                        .font(.system(size: 12))
                        .foregroundStyle(Color.chromeText3)
                        .lineLimit(1)
                }
                Spacer()
                Text(state)
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(tint)
            }
            .padding(12)
            .chromeGlass(radius: 16)
        }
        .buttonStyle(ChromePress())
    }

    private var crewSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            ChromeCaps("JobSnap crew links")
            ForEach(hub.crews) { c in crewRow(c) }
            ChromePill(title: "New crew link", trailing: "link.badge.plus", height: 36, fontSize: 13) {
                crewBusiness = ""
                askCrew = true
            }
        }
    }

    private func crewRow(_ c: StudioCrew) -> some View {
        let link = StudioAPI.url(c.path)?.absoluteString ?? c.path
        let until = Date(timeIntervalSince1970: c.expires).formatted(date: .abbreviated, time: .omitted)
        return HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 3) {
                Text(c.business)
                    .font(.system(size: 15, weight: .medium))
                    .foregroundStyle(Color.chromeText)
                Text("Works until " + until)
                    .font(.system(size: 12))
                    .foregroundStyle(Color.chromeText3)
            }
            Spacer()
            if let u = URL(string: link) {
                ShareLink(item: u) {
                    Image(systemName: "square.and.arrow.up")
                        .foregroundStyle(Color.chromeIce)
                        .frame(width: 40, height: 40)
                }
                .accessibilityLabel("Share the crew link")
            }
            Button {
                hub.stop(c)
            } label: {
                Image(systemName: "xmark.circle")
                    .foregroundStyle(Color.chromeWarm)
                    .frame(width: 40, height: 40)
            }
            .accessibilityLabel("Turn the crew link off")
        }
        .padding(12)
        .chromeGlass(radius: 16)
    }
}
