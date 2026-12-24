import SwiftUI
import TonalCore

/// The headphone search, opened from the strip above it.
struct HeadphoneSection: View {
    @EnvironmentObject var store: Store
    @ObservedObject var catalog: CatalogLoader
    @State private var query = ""
    @State private var picking: Headphone.ID?
    @FocusState private var focused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            TextField("Model", text: $query, prompt: Text("Model").foregroundStyle(Color.inkSoft)).font(.plate(18)).ruled(.ink)
                .focused($focused)
                .padding(.bottom, 8)
            if let failure = catalog.failure {
                HStack {
                    Text(failure).font(.plate(12, .medium)).foregroundStyle(Color.alarm).fixedSize(horizontal: false, vertical: true)
                    Spacer()
                    Button("Retry") { Task { await catalog.load() } }.buttonStyle(BarKeyStyle())
                }
            } else if let list = catalog.catalog {
                let found = list.search(query, limit: 6)
                ForEach(found) { h in
                    Button {
                        picking = h.id
                        Task { await store.applyCorrection(h); picking = nil }
                    } label: {
                        HStack {
                            Text(h.name).lineLimit(1)
                            Spacer()
                            if picking == h.id { ProgressView().controlSize(.mini) }
                        }
                        .padding(.vertical, 5)
                    }
                    .buttonStyle(PrintStyle())
                    .disabled(picking != nil)
                }
                if found.isEmpty, !query.isEmpty { Text("No matches").foregroundStyle(Color.inkSoft).padding(.vertical, 5) }
            } else {
                ProgressView().controlSize(.small)
            }
            HStack(spacing: 10) {
                Button("Import file…") { store.importCorrection() }
                if store.profile.correction != nil { Button("Remove") { store.setCorrection(nil) } }
                Spacer()
                Button("Close") { store.expanded = nil }
            }
            .buttonStyle(BarKeyStyle())
            .padding(.top, 14)
        }
        .task {
            // The output is often named after the headphones: start from there.
            if query.isEmpty { query = store.outputName }
            focused = true
            await catalog.load()
            if let list = catalog.catalog, query == store.outputName, list.search(query, limit: 1).isEmpty { query = "" }
        }
    }
}

/// The listening test. Takes the place of the curve and its keys while it runs.
struct TastingView: View {
    @EnvironmentObject var store: Store
    let test: TasteTest
    let side: TasteTest.Side

    var body: some View {
        VStack(spacing: 18) {
            Glass {
                VStack(spacing: 20) {
                    HStack(alignment: .firstTextBaseline) {
                        Text(TasteTest.regions[min(test.region, TasteTest.regions.count - 1)].name).font(.plate(22, .medium))
                        Spacer()
                        Text("\(test.region + 1) of \(TasteTest.regions.count)").font(.plate(12)).foregroundStyle(Color.print.opacity(0.62))
                    }
                    HStack(spacing: 0) {
                        choice("A", .a)
                        Color.print.opacity(0.2).frame(width: 1)
                        choice("B", .b)
                    }
                    .fixedSize(horizontal: false, vertical: true)
                }
                .padding(.top, 14).padding(.bottom, 20)
            }
            .padding(.horizontal, Plate.glassInset)
            HStack(spacing: 10) {
                Button("Cancel") { store.listening = .normal }
                Spacer()
                Button("Same") { store.answer(nil) }
                Button(side == .a ? "Prefer A" : "Prefer B") { store.answer(side) }.buttonStyle(BarKeyStyle(isOn: true))
            }
            .buttonStyle(BarKeyStyle())
            .padding(.horizontal, Plate.inset)
        }
    }

    private func choice(_ name: String, _ s: TasteTest.Side) -> some View {
        Button { store.listening = .tasting(test, s) } label: {
            Text(name).font(.plate(120, .bold)).foregroundStyle(side == s ? Color.signal : Color.print.opacity(0.28))
                .frame(maxWidth: .infinity)
        }
        .buttonStyle(PrintStyle())
        .accessibilityAddTraits(side == s ? .isSelected : [])
    }
}
