import CoreAudio
import SwiftUI
import TonalCore

struct OutputDevice: Identifiable, Equatable {
    let id: AudioObjectID
    let name: String
}

/// The output's name; opens in place into the device list and how the output places the two channels.
struct OutputSection: View {
    @EnvironmentObject var store: Store

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(store.outputs) { device in
                Button { store.select(device) } label: {
                    HStack {
                        Text(device.name).lineLimit(1)
                        Spacer()
                        if device.id == store.output { Image(systemName: "checkmark").foregroundStyle(Color.accentColor) }
                    }
                    .padding(.vertical, 4).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(device.id == store.output ? .isSelected : [])
            }
            HStack(spacing: 8) {
                Text("Balance")
                Spacer()
                Text("L").font(.caption).foregroundStyle(.secondary)
                Slider(value: Binding(get: { store.profile.stage.balance },
                                      set: { store.profile.stage.balance = abs($0) < 0.04 ? 0 : $0 }), in: -1...1)
                    .frame(width: 160).accessibilityLabel("Balance")
                Text("R").font(.caption).foregroundStyle(.secondary)
            }
            .padding(.top, 12)
            option("Crossfeed", $store.profile.stage.crossfeed).help("Blends the channels like speakers in a room. For headphones.")
                .padding(.top, 8)
            option("Mono", $store.profile.stage.mono).padding(.top, 8)
        }
    }

    private func option(_ name: String, _ value: Binding<Bool>) -> some View {
        HStack {
            Text(name)
            Spacer()
            Toggle(name, isOn: value).toggleStyle(.switch).controlSize(.mini).labelsHidden()
        }
    }
}
