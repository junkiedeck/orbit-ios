import SwiftUI
import UIKit

// ORBIT 3.0 phase 4, Hunt: one screen for finding the next client. Hot Signals (who's reading their preview right now),
// street leads (signs and banners Street Scanner or Enhance saved) and spotted work trucks, plus the two camera tools.

final class HuntModel: ObservableObject {
    @Published private(set) var hot: [HotPage] = []
    @Published private(set) var street: [StreetLead] = []
    @Published private(set) var spotted: [SpottedTruck] = []
    @Published private(set) var loading = false
    @Published var problem: String?

    func load() {
        loading = true
        Task { [weak self] in
            do {
                let r = try await HuntAPI.load()
                await MainActor.run {
                    self?.hot = r.hot
                    self?.street = r.street
                    self?.spotted = r.spotted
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

    func dismiss(_ lead: StreetLead) {
        street.removeAll { $0.id == lead.id }
        Task { try? await HuntAPI.dismiss(lead.id) }
    }

    func forget(_ page: HotPage) {
        hot.removeAll { $0.slug == page.slug }
        Task { try? await HuntAPI.forget(page.slug) }
    }
}

struct HuntView: View {
    @Environment(\.dismiss) private var dismiss
    @StateObject private var hunt = HuntModel()
    @State private var scanning = false
    @State private var enhancing = false

    var body: some View {
        ZStack {
            EarsBackdrop()
            ScrollView(.vertical, showsIndicators: false) {
                VStack(alignment: .leading, spacing: 16) {
                    EarsHeader(caps: "Hunt", title: "Find the next client") { dismiss() }
                    HStack(spacing: 12) {
                        tool("Street Scanner", "Signs, banners and work trucks, hands off", "car.side") { scanning = true }
                        tool("Enhance", "Read a sign or number across the street", "plus.magnifyingglass") {
                            enhancing = true
                        }
                    }
                    if let p = hunt.problem { EarsNote(text: p, warn: true) }
                    hotSection
                    streetSection
                    trucksSection
                }
                .padding(.horizontal, 18)
                .padding(.bottom, 24)
            }
            .refreshable { hunt.load() }
        }
        .preferredColorScheme(.dark)
        .onAppear { hunt.load() }
        .fullScreenCover(isPresented: $scanning, onDismiss: { hunt.load() }) { HuntScannerView() }
        .fullScreenCover(isPresented: $enhancing, onDismiss: { hunt.load() }) { EnhanceView() }
    }

    private func tool(_ title: String, _ sub: String, _ icon: String, _ action: @escaping () -> Void) -> some View {
        Button {
            Haptics.tap()
            action()
        } label: {
            VStack(alignment: .leading, spacing: 8) {
                Image(systemName: icon)
                    .font(.system(size: 22))
                    .foregroundStyle(Color.chromeIce)
                Text(title)
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(Color.chromeText)
                Text(sub)
                    .font(.system(size: 11.5))
                    .foregroundStyle(Color.chromeText2)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
            }
            .padding(14)
            .frame(maxWidth: .infinity, minHeight: 128, alignment: .topLeading)
            .chromeGlass(radius: 20)
        }
        .buttonStyle(ChromePress())
    }

    // MARK: Hot Signals

    @ViewBuilder private var hotSection: some View {
        ChromeCaps("Hot Signals")
        if hunt.hot.isEmpty {
            EarsNote(text: hunt.loading ? "Loading…"
                     : "When a prospect opens the preview site you made them, it shows up here and Rose tells you. "
                       + "Open a preview with ?me=1 on the end once, and your own views stop counting.")
        }
        ForEach(hunt.hot) { p in hotRow(p) }
    }

    private func hotRow(_ p: HotPage) -> some View {
        let mins = Int((p.seconds / 60).rounded())
        let read: String = p.seconds >= 60 ? "\(mins) min read" : "\(Int(p.seconds)) s read"
        let when = Date(timeIntervalSince1970: p.last).formatted(.relative(presentation: .named))
        let opened: String = "Opened \(p.opens)× · " + read + " · " + when
        return VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(p.name)
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(Color.chromeText)
                    .lineLimit(1)
                Spacer()
                if p.week > 0 {
                    Text(p.week >= 3 ? "HOT" : "warm")
                        .font(.system(size: 11, weight: .bold))
                        .foregroundStyle(p.week >= 3 ? Color.chromeWarm : Color.chromeIce)
                }
            }
            Text(opened)
                .font(.system(size: 12))
                .foregroundStyle(Color.chromeText2)
            if !p.sections.isEmpty {
                Text("Looked at: " + p.sections.joined(separator: ", "))
                    .font(.system(size: 12))
                    .foregroundStyle(Color.chromeText3)
                    .lineLimit(2)
            }
            HStack(spacing: 10) {
                if let u = HuntAPI.call(p.phone) {
                    Link(destination: u) {
                        Label("Call " + p.phone, systemImage: "phone.fill")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(Color.chromeOnline)
                    }
                }
                Spacer()
                if let page = StudioAPI.url(p.path) {
                    Link(destination: page) {
                        Image(systemName: "safari").foregroundStyle(Color.chromeIce).frame(width: 36, height: 36)
                    }
                    .accessibilityLabel("Open the page")
                }
            }
        }
        .padding(12)
        .chromeGlass(radius: 16)
        .contextMenu {
            Button("Forget these visits", role: .destructive) { hunt.forget(p) }
        }
    }

    // MARK: street leads

    @ViewBuilder private var streetSection: some View {
        ChromeCaps("Street leads")
        if hunt.street.isEmpty {
            EarsNote(text: "Businesses Street Scanner or Enhance read that your lists don't have yet land here.")
        }
        ForEach(hunt.street) { s in streetRow(s) }
    }

    private func streetRow(_ s: StreetLead) -> some View {
        let seen: String = s.seen > 1 ? "Seen \(s.seen) times" : "Seen once"
        let when = Date(timeIntervalSince1970: s.last).formatted(.relative(presentation: .named))
        return VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(s.name)
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(Color.chromeText)
                    .lineLimit(1)
                Spacer()
                if !s.banner.isEmpty {
                    Text(s.banner)
                        .font(.system(size: 11, weight: .bold))
                        .foregroundStyle(Color.chromeWarm)
                }
            }
            Text(seen + " · " + when)
                .font(.system(size: 12))
                .foregroundStyle(Color.chromeText2)
            HStack(spacing: 10) {
                if let u = HuntAPI.call(s.phone) {
                    Link(destination: u) {
                        Label("Call " + s.phone, systemImage: "phone.fill")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(Color.chromeOnline)
                    }
                }
                Spacer()
                if let m = s.map {
                    Link(destination: m) {
                        Image(systemName: "map").foregroundStyle(Color.chromeIce).frame(width: 36, height: 36)
                    }
                    .accessibilityLabel("Show where")
                }
                Button {
                    Haptics.tap()
                    hunt.dismiss(s)
                } label: {
                    Image(systemName: "xmark.circle").foregroundStyle(Color.chromeText3).frame(width: 36, height: 36)
                }
                .accessibilityLabel("Not a lead")
            }
        }
        .padding(12)
        .chromeGlass(radius: 16)
    }

    // MARK: work trucks

    @ViewBuilder private var trucksSection: some View {
        ChromeCaps("Work trucks spotted")
        if hunt.spotted.isEmpty {
            EarsNote(text: "Street Scanner reads the CCB number on a contractor's truck; who it is shows up here.")
        }
        ForEach(hunt.spotted) { t in truckRow(t) }
    }

    private func truckRow(_ t: SpottedTruck) -> some View {
        let years: String = t.isNew ? "Brand new licence" : "Licensed \(Int(t.years)) years"
        let who: String = t.owner.isEmpty ? years : t.owner + " · " + years
        return VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(t.name)
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(Color.chromeText)
                    .lineLimit(1)
                Spacer()
                Text("CCB " + t.license)
                    .font(.system(size: 11, weight: .semibold, design: .monospaced))
                    .foregroundStyle(Color.chromeText3)
            }
            Text(who)
                .font(.system(size: 12))
                .foregroundStyle(t.isNew ? Color.chromeWarm : Color.chromeText2)
            if !t.site.isEmpty {
                Text(t.site)
                    .font(.system(size: 12))
                    .foregroundStyle(Color.chromeText3)
            }
            if let u = HuntAPI.call(t.phone) {
                Link(destination: u) {
                    Label("Call " + t.phone, systemImage: "phone.fill")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(Color.chromeOnline)
                }
            }
        }
        .padding(12)
        .chromeGlass(radius: 16)
    }
}
