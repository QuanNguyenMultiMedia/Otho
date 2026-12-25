import CoreAudio
import SwiftUI
import TonalCore

struct OutputDevice: Identifiable, Equatable {
    let id: AudioObjectID
    let name: String
}

/// Opened from the output's name above it: the device list and how the output places the two channels.
struct OutputSection: View {
    @EnvironmentObject var store: Store

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(store.outputs) { device in
                let isCurrent = device.id == store.output
                Button { store.select(device) } label: {
                    Text(device.name).frame(maxWidth: .infinity, alignment: .leading).padding(.vertical, Look.tight)
                }
                .buttonStyle(Word(chosen: isCurrent))
                .accessibilityAddTraits(isCurrent ? .isSelected : [])
            }
            HStack(spacing: Look.near) {
                Text("Balance").padding(.trailing, Look.near)
                Text("L").font(.otho(.small)).foregroundStyle(Color.soft)
                Fader(name: "Balance", value: $store.profile.stage.balance, travel: .balance)
                Text("R").font(.otho(.small)).foregroundStyle(Color.soft)
            }
            .padding(.top, Look.apart)
            HStack(spacing: Look.far) {
                Toggle("Crossfeed", isOn: $store.profile.stage.crossfeed).help("Blends the channels like speakers in a room. For headphones.")
                Toggle("Mono", isOn: $store.profile.stage.mono)
            }
            .toggleStyle(DotSwitch())
            .padding(.top, Look.near)
        }
    }
}
