import CoreLocation
import SwiftUI
import UIKit

// MARK: - DISCOVER (ORBIT 2.0): Scout. Search a town, "Near me", and the businesses around you that need a website.
// The holographic Earth loop ("discover_bg") plays behind this tab: ShellRoot swaps its one background video to it
// while Discover is showing, so two videos never run at once.

struct ShellDiscover: View {
    let show: (ShellScreen) -> Void

    @ObservedObject private var store = ShellDiscoverStore.shared
    @State private var query = ""
    @State private var towns: [ScoutHistory.Town] = []
    @FocusState private var typing: Bool

    var body: some View {
        ScrollView(.vertical, showsIndicators: false) {
            VStack(alignment: .leading, spacing: 0) {
                header
                searchRow
                    .padding(.top, 16)
                if !towns.isEmpty {
                    recent
                        .padding(.top, 14)
                }
                // the holographic Earth shows through here
                Color.clear
                    .frame(height: 150)
                    .accessibilityHidden(true)
                opportunities
            }
            .padding(.horizontal, 16)
            .padding(.top, 6)
            .padding(.bottom, 124)
        }
        .scrollDismissesKeyboard(.interactively)
        .refreshable { await store.load(force: true) }
        .ignoresSafeArea(.container, edges: .bottom)
        .task { await store.load() }
        .onAppear {
            towns = Array(ScoutHistory.all.suffix(8).reversed())
        }
    }

    // MARK: header + search

    private var header: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Discover")
                .font(.system(size: 34, weight: .light))
                .foregroundStyle(Color.chromeText)
            Text("Scout a town for businesses that need a real website.")
                .font(.system(size: 13.5))
                .foregroundStyle(Color.chromeText2)
        }
        .padding(.top, 8)
        .accessibilityElement(children: .combine)
    }

    private var searchRow: some View {
        HStack(spacing: 10) {
            HStack(spacing: 10) {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 15))
                    .foregroundStyle(Color.chromeText2)
                TextField("", text: $query, prompt: Text("Scout a town…").foregroundColor(Color.white.opacity(0.4)))
                    .font(.system(size: 16))
                    .foregroundStyle(Color.chromeText)
                    .focused($typing)
                    .submitLabel(.go)
                    .onSubmit(scout)
                    .autocorrectionDisabled()
                    .textInputAutocapitalization(.words)
                if !query.isEmpty {
                    Button(action: scout) {
                        Image(systemName: "arrow.right")
                            .font(.system(size: 14, weight: .medium))
                            .foregroundStyle(Color.chromeText)
                            .frame(width: 44, height: 44)
                            .contentShape(Rectangle())
                    }
                    .accessibilityLabel("Scout this town")
                }
            }
            .padding(.leading, 16)
            .padding(.trailing, query.isEmpty ? 16 : 2)
            .frame(height: 50)
            .chromeGlassCapsule()
            Button(action: nearMe) {
                HStack(spacing: 6) {
                    Image(systemName: "location.fill")
                        .font(.system(size: 13))
                    Text("Near me")
                        .font(.system(size: 14))
                        .lineLimit(1)
                }
                .foregroundStyle(Color.chromeText)
                .padding(.horizontal, 15)
                .frame(height: 50)
                .chromeGlassCapsule()
                .contentShape(Capsule())
            }
            .buttonStyle(ChromePress())
            .accessibilityLabel("Scout near me")
        }
    }

    /// The towns already scouted: one tap flies back.
    private var recent: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(towns, id: \.self) { t in
                    Button {
                        Haptics.tap()
                        let c = CLLocationCoordinate2D(latitude: t.lat, longitude: t.lon)
                        show(.scout(ScoutTrip(target: .coord(c, t.name))))
                    } label: {
                        HStack(spacing: 6) {
                            Image(systemName: "clock.arrow.circlepath")
                                .font(.system(size: 11))
                                .foregroundStyle(Color.chromeText2)
                            Text(t.name)
                                .font(.system(size: 13))
                                .foregroundStyle(Color.chromeText)
                                .lineLimit(1)
                            if t.hot > 0 {
                                Text("\(t.hot)")
                                    .font(.system(size: 11, weight: .medium))
                                    .monospacedDigit()
                                    .foregroundStyle(Color.orbitHot)
                            }
                        }
                        .padding(.horizontal, 13)
                        .frame(height: 36)
                        .chromeGlassCapsule()
                        .frame(minHeight: 44)
                        .contentShape(Capsule())
                    }
                    .buttonStyle(ChromePress())
                    .accessibilityLabel("Scout \(t.name) again")
                }
            }
            .padding(.horizontal, 1)
        }
    }

    // MARK: opportunities

    @ViewBuilder
    private var opportunities: some View {
        HStack(alignment: .center) {
            ChromeCaps("Opportunities " + store.area)
            Spacer()
            if store.loading {
                ProgressView()
                    .controlSize(.small)
                    .tint(Color.white)
            }
        }
        .padding(.bottom, 10)
        if store.places.isEmpty {
            if store.loading {
                note("Scout is reading the map street by street… (a first scan of an area takes about 15 s)")
            } else if let f = store.failure {
                note(f, retry: true)
            } else {
                note("–")
            }
        } else {
            LazyVStack(spacing: 10) {
                ForEach(Array(store.places.prefix(14))) { b in
                    card(b)
                }
            }
        }
    }

    private func card(_ b: Biz) -> some View {
        let score: Int = b.score
        let kindLine: String = [b.kind, b.away].filter { !$0.isEmpty }.joined(separator: " · ")
        let detail: String = kindLine.isEmpty ? (b.phone.isEmpty ? "Business" : b.phone) : kindLine
        return ZStack(alignment: .trailing) {
            Button {
                Haptics.tap()
                go(b)
            } label: {
                HStack(spacing: 14) {
                    ShellScoreRing(score: score, color: b.color)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(b.name)
                            .font(.system(size: 15.5))
                            .foregroundStyle(Color.chromeText)
                            .lineLimit(1)
                        Text(detail)
                            .font(.system(size: 12))
                            .foregroundStyle(Color.chromeText2)
                            .lineLimit(1)
                        Text(b.tierLabel)
                            .font(.system(size: 9.5, weight: .medium))
                            .tracking(0.8)
                            .foregroundStyle(b.color.opacity(0.9))
                            .lineLimit(1)
                    }
                    Spacer(minLength: 4)
                }
                .padding(.leading, 12)
                .padding(.vertical, 12)
                .padding(.trailing, b.website.isEmpty ? 12 : 84)
                .frame(maxWidth: .infinity, alignment: .leading)
                .chromeGlass(radius: 20)
                .contentShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
            }
            .buttonStyle(ChromePress())
            .accessibilityLabel("\(b.name), score \(score). \(b.tierLabel.capitalized).")
            .accessibilityHint("Opens the map around it")
            if !b.website.isEmpty {
                Button {
                    Haptics.tap()
                    show(.xray(name: b.name, url: b.website))
                } label: {
                    HStack(spacing: 5) {
                        Image(systemName: "waveform.path.ecg.rectangle")
                            .font(.system(size: 11))
                        Text("X-Ray")
                            .font(.system(size: 12.5))
                    }
                    .foregroundStyle(Color.chromeText)
                    .padding(.horizontal, 11)
                    .frame(height: 32)
                    .chromeInsetCapsule()
                    .frame(minHeight: 44)
                    .contentShape(Capsule())
                }
                .buttonStyle(ChromePress())
                .padding(.trailing, 10)
                .accessibilityLabel("Website X-Ray for \(b.name)")
            }
        }
    }

    private func note(_ text: String, retry: Bool = false) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(text)
                .font(.system(size: 13.5))
                .foregroundStyle(Color.chromeText2)
                .fixedSize(horizontal: false, vertical: true)
            if retry {
                ChromePill(title: "Try again", trailing: "arrow.clockwise") {
                    Task { await store.load(force: true) }
                }
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .chromeGlass(radius: 20)
    }

    // MARK: actions

    private func scout() {
        let q: String = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else { return }
        typing = false
        Haptics.tap()
        OrbitRouter.shared.route = .scout(q)
    }

    private func nearMe() {
        typing = false
        Haptics.tap()
        OrbitRouter.shared.route = .here
    }

    /// Fly Scout to the business's block (its town when the map knows it).
    private func go(_ b: Biz) {
        let label: String = b.town.isEmpty ? store.areaName : b.town
        if let c = b.coord, CLLocationCoordinate2DIsValid(c) {
            show(.scout(ScoutTrip(target: .coord(c, label))))
        } else if let c = store.center {
            show(.scout(ScoutTrip(target: .coord(c, label))))
        } else {
            show(.scout(ScoutTrip(target: .here)))
        }
    }
}

/// A business's Opportunity Score as a ring in its heat colour.
private struct ShellScoreRing: View {
    let score: Int
    let color: Color

    var body: some View {
        let frac: CGFloat = CGFloat(max(0, min(100, score))) / 100
        return ZStack {
            Circle()
                .stroke(Color.white.opacity(0.12), lineWidth: 2.5)
            Circle()
                .trim(from: 0, to: frac)
                .stroke(color, style: StrokeStyle(lineWidth: 2.5, lineCap: .round))
                .rotationEffect(.degrees(-90))
            Text("\(score)")
                .font(.system(size: 13, weight: .medium))
                .monospacedDigit()
                .foregroundStyle(Color.chromeText)
        }
        .frame(width: 40, height: 40)
        .accessibilityHidden(true)
    }
}

// MARK: - The businesses around you (GET /api/studio/nearby, decoded the way ScoutStore does)

@MainActor
final class ShellDiscoverStore: ObservableObject {
    static let shared = ShellDiscoverStore()

    @Published private(set) var places: [Biz] = []
    @Published private(set) var loading = false
    @Published private(set) var failure: String?
    @Published private(set) var area = "near you"
    @Published private(set) var areaName = "Near you"
    private(set) var center: CLLocationCoordinate2D?
    private var loadedAt = Date.distantPast

    /// At most every 10 minutes unless forced (the PC caches the area, but there is no need to ask).
    func load(force: Bool = false) async {
        guard !loading else { return }
        guard force || places.isEmpty || Date().timeIntervalSince(loadedAt) > 600 else { return }
        guard RoseStore.isPaired else {
            failure = "Pair ORBIT with Rose's PC to scout."
            return
        }
        loading = true
        failure = nil
        let spot: ShellSpot = ShellSpot.current()
        center = CLLocationCoordinate2D(latitude: spot.lat, longitude: spot.lon)
        area = spot.local ? "near you" : "around Roseburg"
        areaName = spot.local ? "Near you" : "Roseburg"
        let path: String = String(format: "/api/studio/nearby?lat=%.5f&lon=%.5f&r=2500", spot.lat, spot.lon)
        do {
            let j: [String: Any] = try await RoseAPI.json(path, timeout: 60)
            let found: [Biz] = ShellDiscoverStore.decode(j)
            places = found
            loadedAt = Date()
            if found.isEmpty {
                failure = (j["error"] as? String).map { "Scout hit a snag: \($0)" } ?? "No businesses on the map here."
            }
        } catch {
            failure = (error as? LocalizedError)?.errorDescription ?? "Rose's PC didn't answer."
        }
        loading = false
    }

    static func decode(_ j: [String: Any]) -> [Biz] {
        let raw: [[String: Any]] = j["places"] as? [[String: Any]] ?? []
        var out: [Biz] = []
        out.reserveCapacity(raw.count)
        for p in raw {
            let b = Biz(name: p["name"] as? String ?? "?",
                        kind: (p["kind"] as? String ?? "").capitalized,
                        address: p["address"] as? String ?? "",
                        phone: p["phone"] as? String ?? "",
                        website: p["website"] as? String ?? "",
                        town: p["town"] as? String ?? "",
                        distance: p["distance"] as? Double ?? -1,
                        lat: p["lat"] as? Double,
                        lon: p["lon"] as? Double,
                        verified: p["verified"] as? Bool ?? false,
                        owner: p["owner"] as? String ?? "",
                        rank: p["score"] as? Double ?? 0,
                        why: p["why"] as? String ?? "")
            out.append(b)
        }
        return out.sorted { $0.score > $1.score }
    }
}
