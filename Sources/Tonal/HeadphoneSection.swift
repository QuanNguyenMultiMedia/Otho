import SwiftUI
import TonalCore

/// The headphone row. Its name button grows into the search field, in place.
struct HeadphoneSection: View {
    @EnvironmentObject var store: Store
    @ObservedObject var catalog: CatalogLoader
    @Namespace private var space
    @State private var query = ""
    @State private var picking: Headphone.ID?
    @FocusState private var focused: Bool

    private var isOpen: Bool { store.expanded == .headphones }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Text("Headphones")
                Spacer()
                if isOpen {
                    Button("Close") { store.expanded = nil }.controlSize(.small)
                } else {
                    Button { store.expanded = .headphones } label: { Text(store.profile.correction?.name ?? "None").lineLimit(1) }
                        .controlSize(.small)
                        .matchedGeometryEffect(id: "field", in: space, anchor: .topTrailing)
                }
            }
            if isOpen { search.controlSize(.small) }
        }
        .animation(.easeOut(duration: 0.2), value: isOpen)
    }

    private var search: some View {
        VStack(alignment: .leading, spacing: 4) {
            TextField("Model", text: $query)
                .textFieldStyle(.roundedBorder)
                .focused($focused)
                .matchedGeometryEffect(id: "field", in: space, anchor: .topTrailing)
                .padding(.bottom, 4)
            if let failure = catalog.failure {
                HStack {
                    Text(failure).font(.callout).foregroundStyle(.red).fixedSize(horizontal: false, vertical: true)
                    Spacer()
                    Button("Retry") { Task { await catalog.load() } }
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
                        .padding(.vertical, 4)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .disabled(picking != nil)
                }
                if found.isEmpty, !query.isEmpty { Text("No matches").foregroundStyle(.secondary).padding(.vertical, 4) }
            } else {
                ProgressView().controlSize(.small)
            }
            HStack {
                Button("Import file…") { store.importCorrection() }
                if store.profile.correction != nil { Button("Remove") { store.setCorrection(nil) } }
            }
            .padding(.top, 8)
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

/// The listening test. Takes the place of the tone curve while it runs.
struct TastingView: View {
    @EnvironmentObject var store: Store
    let test: TasteTest
    let side: TasteTest.Side

    var body: some View {
        VStack(spacing: 24) {
            HStack(alignment: .firstTextBaseline) {
                Text(TasteTest.regions[min(test.region, TasteTest.regions.count - 1)].name).font(.title2.weight(.semibold))
                Spacer()
                Text("\(test.region + 1) of \(TasteTest.regions.count)").font(.callout.monospacedDigit()).foregroundStyle(.secondary)
            }
            HStack(spacing: 8) {
                choice("A", .a)
                choice("B", .b)
            }
            HStack(spacing: 8) {
                Button("Cancel") { store.listening = .normal }
                Spacer()
                Button("Same") { store.answer(nil) }
                // Drawn here: the system's prominent style loses its label in this panel.
                Button { store.answer(side) } label: {
                    Text(side == .a ? "Prefer A" : "Prefer B").foregroundStyle(.white).padding(.horizontal, 10).padding(.vertical, 3)
                        .background(RoundedRectangle(cornerRadius: 5).fill(Color.mark)).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.vertical, 12)
    }

    private func choice(_ name: String, _ s: TasteTest.Side) -> some View {
        Button { store.listening = .tasting(test, s) } label: {
            Text(name).font(.title3.weight(.medium)).foregroundStyle(side == s ? Color.white : Color.primary).frame(maxWidth: .infinity).padding(.vertical, 12)
                .background(RoundedRectangle(cornerRadius: 8).fill(side == s ? Color.mark : Color.primary.opacity(0.07)))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(side == s ? .isSelected : [])
    }
}
