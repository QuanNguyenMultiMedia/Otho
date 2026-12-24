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
                    HStack(spacing: 10) {
                        Circle().fill(isCurrent ? Color.signal : Color.groove).frame(width: 7, height: 7)
                        Text(device.name).font(.plate(13, isCurrent ? .medium : .regular)).lineLimit(1)
                        Spacer(minLength: 0)
                    }
                    .padding(.vertical, 5)
                }
                .buttonStyle(PrintStyle())
                .accessibilityAddTraits(isCurrent ? .isSelected : [])
            }
            HStack(spacing: 10) {
                Text("Balance").font(.plate(12)).padding(.trailing, 14)
                Text("L").font(.plate(11)).foregroundStyle(Color.inkSoft)
                Fader(name: "Balance", value: $store.profile.stage.balance, travel: .balance)
                Text("R").font(.plate(11)).foregroundStyle(Color.inkSoft)
            }
            .padding(.top, 14)
            HStack(spacing: 32) {
                Toggle("Crossfeed", isOn: $store.profile.stage.crossfeed).help("Blends the channels like speakers in a room. For headphones.")
                Toggle("Mono", isOn: $store.profile.stage.mono)
            }
            .toggleStyle(SlideSwitch())
            .padding(.top, 12)
        }
    }
}
