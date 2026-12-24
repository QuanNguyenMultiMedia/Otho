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
                let isCurrent = device.id == store.output
                Button { store.select(device) } label: {
                    Text(device.name).frame(maxWidth: .infinity, alignment: .leading).padding(.vertical, 5)
                }
                .buttonStyle(Word(chosen: isCurrent))
                .accessibilityAddTraits(isCurrent ? .isSelected : [])
            }
            HStack(spacing: 10) {
                Text("Balance").font(.otho(12)).padding(.trailing, 12)
                Text("L").font(.otho(11)).foregroundStyle(Color.soft)
                Fader(name: "Balance", value: $store.profile.stage.balance, travel: .balance)
                Text("R").font(.otho(11)).foregroundStyle(Color.soft)
            }
            .padding(.top, 16)
            HStack(spacing: 32) {
                Toggle("Crossfeed", isOn: $store.profile.stage.crossfeed).help("Blends the channels like speakers in a room. For headphones.")
                Toggle("Mono", isOn: $store.profile.stage.mono)
            }
            .toggleStyle(SlideSwitch())
            .padding(.top, 12)
        }
    }
}
