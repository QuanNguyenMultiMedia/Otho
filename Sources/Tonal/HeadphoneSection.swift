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
            TextField("Model", text: $query, prompt: Text("Model").foregroundStyle(Color.soft)).font(.otho(17)).ruled(.ink)
                .focused($focused)
                .padding(.bottom, 8)
            if let failure = catalog.failure {
                HStack {
                    Text(failure).font(.otho(12, bold: true)).foregroundStyle(Color.alarm).fixedSize(horizontal: false, vertical: true)
                    Spacer()
                    Button("Retry") { Task { await catalog.load() } }.buttonStyle(Word(chosen: true))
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
                    .buttonStyle(Press())
                    .disabled(picking != nil)
                }
                if found.isEmpty, !query.isEmpty { Text("No matches").foregroundStyle(Color.soft).padding(.vertical, 5) }
            } else {
                ProgressView().controlSize(.small)
            }
            HStack(spacing: 20) {
                Button("Import file…") { store.importCorrection() }
                if store.profile.correction != nil { Button("Remove") { store.setCorrection(nil) } }
                Spacer()
                Button("Close") { store.expanded = nil }
            }
            .buttonStyle(Word())
            .padding(.top, 16)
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
        VStack(spacing: 0) {
            HStack(spacing: 16) {
                Face(wearing: true, skin: .signal, ground: .ground).frame(height: 68).accessibilityHidden(true)
                VStack(alignment: .leading, spacing: Look.tight) {
                    Text(TasteTest.regions[min(test.region, TasteTest.regions.count - 1)].name).font(.otho(24, bold: true))
                    Text("\(test.region + 1) of \(TasteTest.regions.count)").foregroundStyle(Color.soft)
                }
                Spacer(minLength: 0)
            }
            HStack(spacing: 0) {
                choice("A", .a)
                choice("B", .b)
            }
            .padding(.top, 24)
            HStack(spacing: 20) {
                Button("Cancel") { store.listening = .normal }
                Spacer()
                Button("Same") { store.answer(nil) }
                Button(side == .a ? "Prefer A" : "Prefer B") { store.answer(side) }.buttonStyle(Word(chosen: true))
            }
            .buttonStyle(Word())
            .padding(.top, 24)
        }
        .padding(.horizontal, Look.inset)
    }

    private func choice(_ name: String, _ s: TasteTest.Side) -> some View {
        Button { store.listening = .tasting(test, s) } label: {
            Text(name).font(.otho(128, bold: true)).foregroundStyle(side == s ? Color.signal : Color.off)
                .frame(maxWidth: .infinity)
        }
        .buttonStyle(Press())
        .accessibilityAddTraits(side == s ? .isSelected : [])
    }
}
