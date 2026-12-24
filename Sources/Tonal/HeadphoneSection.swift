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
            TextField("Model", text: $query, prompt: Text("Model").foregroundStyle(Color.soft)).font(.otho(.lead)).ruled(.ink)
                .focused($focused)
                .padding(.bottom, Look.near)
            if let failure = catalog.failure {
                HStack {
                    Text(failure).font(.otho(.body, bold: true)).foregroundStyle(Color.alarm).fixedSize(horizontal: false, vertical: true)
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
                        .padding(.vertical, Look.tight)
                    }
                    .buttonStyle(Press())
                    .disabled(picking != nil)
                }
                if found.isEmpty, !query.isEmpty { Text("No matches").foregroundStyle(Color.soft).padding(.vertical, Look.tight) }
            } else {
                ProgressView().controlSize(.small)
            }
            HStack(spacing: Look.apart) {
                Button("Import file…") { store.importCorrection() }
                if store.profile.correction != nil { Button("Remove") { store.setCorrection(nil) } }
                Spacer()
                Button("Close") { store.expanded = nil }.buttonStyle(Word(quiet: true))
            }
            .buttonStyle(Word())
            .padding(.top, Look.near)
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
            HStack(spacing: Look.apart * 0.75) {
                Face(wearing: true, skin: .signal, ground: .ground).frame(height: Face.size).accessibilityHidden(true)
                VStack(alignment: .leading, spacing: Look.tight) {
                    Text(TasteTest.regions[min(test.region, TasteTest.regions.count - 1)].name).font(.otho(.display, bold: true))
                    Text("\(test.region + 1) of \(TasteTest.regions.count)").foregroundStyle(Color.soft)
                }
                Spacer(minLength: 0)
            }
            HStack(spacing: 0) {
                choice("A", .a)
                choice("B", .b)
            }
            .padding(.top, Look.apart)
            HStack(spacing: Look.apart) {
                Button("Cancel") { store.listening = .normal }.buttonStyle(Word(quiet: true))
                Spacer()
                Button("Same") { store.answer(nil) }
                Button(side == .a ? "Prefer A" : "Prefer B") { store.answer(side) }.buttonStyle(Word(chosen: true))
            }
            .buttonStyle(Word())
            .padding(.top, Look.apart)
        }
        .padding(.horizontal, Look.inset)
    }

    private func choice(_ name: String, _ s: TasteTest.Side) -> some View {
        Button { store.listening = .tasting(test, s) } label: {
            Text(name).font(.otho(.letter, bold: true)).foregroundStyle(side == s ? Color.signal : Color.off)
                .frame(maxWidth: .infinity)
        }
        .buttonStyle(Press())
        .accessibilityAddTraits(side == s ? .isSelected : [])
    }
}
