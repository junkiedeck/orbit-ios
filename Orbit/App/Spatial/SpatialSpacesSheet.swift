import SwiftUI

// ORBIT SPATIAL MEMORY sheet: save this space (with what that stores spelled out first), load a saved one, delete.

struct SpatialSpacesSheet: View {
    @ObservedObject var rig: SpatialRig
    @Environment(\.dismiss) private var dismiss
    @State private var confirmSave = false

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            ScrollView(.vertical, showsIndicators: false) {
                VStack(alignment: .leading, spacing: 18) {
                    header
                    saveCard
                    if !rig.spaces.isEmpty {
                        ChromeCaps("Saved on this phone")
                            .padding(.top, 4)
                        ForEach(rig.spaces) { meta in
                            row(meta)
                        }
                    }
                }
                .padding(16)
            }
        }
        .preferredColorScheme(.dark)
        .onAppear { rig.refreshSpaces() }
        .confirmationDialog("Save this space?", isPresented: $confirmSave, titleVisibility: .visible) {
            Button("Save on this phone") {
                rig.saveSpace()
                dismiss()
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("ORBIT stores ARKit's map of this room's visual landmarks and your pins. No photos. It stays on this phone, is never uploaded, and you can delete it here any time.")
        }
    }

    private var header: some View {
        HStack(alignment: .center) {
            VStack(alignment: .leading, spacing: 4) {
                ChromeCaps("ORBIT Spatial")
                Text("Spaces")
                    .font(.system(size: 30, weight: .light))
                    .foregroundStyle(Color.chromeText)
            }
            Spacer()
            ChromeCircleButton(icon: "xmark", label: "Close") { dismiss() }
        }
        .padding(.top, 6)
    }

    private var saveCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                ChromeDot(color: rig.mappingReady ? .chromeOnline : .chromeWarm, size: 6)
                Text(rig.mappingReady ? "Map ready to save" : "Keep looking around: the map is still thin")
                    .font(.system(size: 13, weight: .regular))
                    .foregroundStyle(Color.chromeText2)
            }
            Text("Save this room with its \(rig.pinCount) pin\(rig.pinCount == 1 ? "" : "s"). Come back later, load it, and ORBIT puts them back once it recognises the room.")
                .font(.system(size: 14, weight: .regular))
                .foregroundStyle(Color.chromeText)
                .fixedSize(horizontal: false, vertical: true)
            Button {
                Haptics.tap()
                confirmSave = true
            } label: {
                LensChromePillFace(icon: rig.saving ? "hourglass" : "square.and.arrow.down", title: rig.saving ? "Saving…" : "Save this space",
                                   tint: .chromeIce, prominent: true)
            }
            .buttonStyle(ChromePress())
            .disabled(rig.saving || rig.searchingForSpace)
        }
        .padding(16)
        .chromeGlass(radius: 22)
    }

    private func row(_ meta: SpatialSpaceMeta) -> some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
                Text(meta.name)
                    .font(.system(size: 16, weight: .regular))
                    .foregroundStyle(Color.chromeText)
                Text("\(meta.pins.count) pins · \(meta.featurePoints) landmarks · \(meta.mapBytes / 1024) KB")
                    .font(.system(size: 11.5, weight: .regular, design: .monospaced))
                    .foregroundStyle(Color.chromeText3)
            }
            Spacer(minLength: 6)
            Button {
                Haptics.tap()
                rig.loadSpace(meta)
                dismiss()
            } label: {
                LensChromePillFace(icon: "arrow.triangle.2.circlepath", title: "Load", tint: .chromeIce)
            }
            .buttonStyle(ChromePress())
            ChromeCircleButton(icon: "trash", label: "Delete \(meta.name)") { rig.deleteSpace(meta) }
        }
        .padding(14)
        .chromeGlass(radius: 18)
    }
}
