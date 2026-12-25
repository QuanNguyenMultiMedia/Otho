import SwiftUI
import TonalCore

/// The draggable tone curve, a solid form standing on the untouched level. Dots sit on the summed curve; dragging one
/// makes the curve pass through the pointer.
struct CurveEditor: View {
    let tone: Preset
    /// Correction and personal bands under the tone curve, drawn as a thin line.
    var foundation: [Band] = []
    /// Live output behind the curve.
    var live: DSP?
    /// Out of the sound: the form loses its colour.
    var isDimmed = false
    @Binding var selected: UUID?
    /// The pointer is on the button that adds a point: its place shows.
    var isAdding = false
    let onChange: (Preset) -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @FocusState private var hasKeys: Bool
    /// Where the pointer is on the graph.
    @State private var over: CGPoint?
    @State private var ring: CurvePlot.Ring?
    @State private var drag: Drag?
    @State private var hovered: UUID?
    /// The form stands up from the line when it first shows.
    @State private var isRisen = false
    @Environment(\.isOpening) private var isOpening

    /// Taken at mouse down. The scale is held so it doesn't run away from the pointer; travel is measured on the screen
    /// because selecting a band resizes the window, which shifts the gesture's own coordinates.
    private struct Drag {
        let range: Double
        let handle: CGPoint
        let pointer: CGPoint
    }

    private var pointer: CGPoint? { NSApp.currentEvent?.cgEvent?.location }

    private var range: Double { drag?.range ?? CurvePlot.range(tone: tone.bands, foundation: foundation) }

    /// The names of the frequencies stand under the curve.
    private let scaleHeight: CGFloat = 24

    var body: some View {
        GeometryReader { geo in
            let size = CGSize(width: geo.size.width, height: geo.size.height - scaleHeight), range = range
            ZStack(alignment: .topLeading) {
                CurvePlot(tone: isRisen ? tone.bands : [], foundation: isRisen ? foundation : [], axis: axis(size.width), range: range, isHeard: !isDimmed, labels: .otho(.small),
                          live: reduceMotion ? nil : live, ring: ring)
                    .frame(width: size.width, height: size.height)
                ForEach([100.0, 1000, 10000], id: \.self) { freq in
                    Text(freq < 1000 ? "\(Int(freq))" : "\(Int(freq / 1000))k").font(.otho(.small)).foregroundStyle(Color.soft)
                        .position(x: axis(size.width).x(freq), y: size.height + scaleHeight - 6).accessibilityHidden(true)
                }
                if let place = place(size, range) { ghost(place, size, range) }
                ForEach(tone.bands) { band in handle(band, size, range) }
            }
            .onChange(of: selected) {
                guard !reduceMotion, let band = tone.bands.first(where: { $0.id == selected }) else { return }
                ring = .init(place: CGPoint(x: axis(size.width).x(band.frequency), y: y(Curve.level(band: band.id, in: tone.bands), size.height, range)))
            }
            .contentShape(Rectangle())
            .onContinuousHover { if case .active(let point) = $0 { over = point } else { over = nil } }
            .onTapGesture {
                guard over != nil, let place = place(size, range) else { return }
                selected = tone.adding(at: place, onChange)
            }
        }
        .focusable(interactions: .edit)
        .focusEffectDisabled()
        .focused($hasKeys)
        .onKeyPress(keys: [.leftArrow, .rightArrow, .upArrow, .downArrow, .delete, "\u{7F}", .deleteForward, .tab, "\u{19}"], action: press)
        .onChange(of: selected) { if selected != nil { hasKeys = true } }
        .onAppear {
            withAnimation(Motion.swing?.delay(isOpening ? Splash.uncovered : 0)) { isRisen = true }
            hasKeys = true
        }
    }

    /// The frequency a click would add a point at: under the pointer when it is on the curve, or the button's own choice.
    private func place(_ size: CGSize, _ range: Double) -> Double? {
        guard drag == nil, tone.bands.count < Preset.maxBands else { return nil }
        if isAdding { return Curve.openFrequency(among: tone.bands) }
        guard let over, hovered == nil else { return nil }
        let frequency = axis(size.width).frequency(over.x).rounded()
        return abs(y(level(at: frequency), size.height, range) - over.y) < 16 ? frequency : nil
    }

    private func level(at frequency: Double) -> Double { Curve.response(Curve.heard(tone.bands, in: .both), at: frequency) }

    /// The point that isn't there yet, with the plus of the button that adds it.
    private func ghost(_ frequency: Double, _ size: CGSize, _ range: Double) -> some View {
        Circle().fill(Color.ground)
            .overlay(Circle().strokeBorder(Color.ink, lineWidth: 1.5))
            .overlay { Plus().stroke(Color.ink, lineWidth: 1.5).frame(width: 8, height: 8) }
            .frame(width: 22, height: 22)
            .position(x: axis(size.width).x(frequency), y: y(level(at: frequency), size.height, range))
            .allowsHitTesting(false).accessibilityHidden(true)
    }

    /// Arrows move the selected point, finely with Shift; Delete removes it; Tab goes to the next one.
    private func press(_ key: KeyPress) -> KeyPress.Result {
        if key.key == .tab || key.key == "\u{19}" {
            let order = tone.bands.sorted { $0.frequency < $1.frequency }, isBack = key.modifiers.contains(.shift)
            let next = order.firstIndex { $0.id == selected }.map { $0 + (isBack ? -1 : 1) } ?? (isBack ? order.count - 1 : 0)
            guard order.indices.contains(next) else { return .ignored }
            selected = order[next].id
            return .handled
        }
        guard let i = tone.bands.firstIndex(where: { $0.id == selected }) else { return .ignored }
        let band = tone.bands[i], level = Curve.level(band: band.id, in: tone.bands), isFine = key.modifiers.contains(.shift)
        // A twelfth of an octave, or an eighth of that.
        let ratio = pow(2, isFine ? 1.0 / 96 : 1.0 / 12), step = isFine ? 0.1 : 0.5
        switch key.key {
        case .leftArrow: move(band.id, to: max(min((band.frequency / ratio).rounded(), band.frequency - 1), 20), level: level)
        case .rightArrow: move(band.id, to: min(max((band.frequency * ratio).rounded(), band.frequency + 1), 20000), level: level)
        case .upArrow: move(band.id, to: band.frequency, level: level + step)
        case .downArrow: move(band.id, to: band.frequency, level: level - step)
        default: selected = nil; tone.removing(band.id, onChange)
        }
        return .handled
    }

    private func handle(_ band: Band, _ size: CGSize, _ range: Double) -> some View {
        let isSel = band.id == selected
        let level = !isRisen ? 0 : Curve.level(band: band.id, in: tone.bands)
        let center = CGPoint(x: axis(size.width).x(band.frequency), y: y(level, size.height, range))
        return Circle()
            .fill(isSel ? Color.ground : Color.ink)
            .overlay(Circle().strokeBorder(Color.ink, lineWidth: 3))
            .frame(width: isSel ? 22 : 10, height: isSel ? 22 : 10)
            .scaleEffect(hovered == band.id && !isSel ? 1.5 : 1)
            .animation(Motion.touch, value: [isSel, hovered == band.id])
            .contentShape(Circle().inset(by: isSel ? -2 : -8))
            .onHover { hovered = $0 ? band.id : hovered == band.id ? nil : hovered }
            .position(center)
            // Out of its own place on the curve, and back into it.
            .transition(.scale(scale: 0, anchor: UnitPoint(x: center.x / max(size.width, 1), y: center.y / max(size.height + scaleHeight, 1))).combined(with: .opacity))
            .gesture(DragGesture(minimumDistance: 0)
                .onChanged { _ in
                    // Once: opening the band's numbers is animated, following the pointer is not.
                    if selected != band.id { selected = band.id }
                    guard let pointer else { return }
                    hasKeys = true
                    guard let drag else { drag = Drag(range: range, handle: center, pointer: pointer); return }
                    let dx = pointer.x - drag.pointer.x, dy = pointer.y - drag.pointer.y
                    guard hypot(dx, dy) > 1 else { return }
                    move(band.id, to: axis(size.width).frequency(drag.handle.x + dx).rounded(), level: g(drag.handle.y + dy, size.height, drag.range))
                }
                // The scale settles around what was made.
                .onEnded { _ in withAnimation(Motion.swing) { drag = nil } })
            .accessibilityElement()
            .accessibilityLabel(Text("\(band.frequency, format: .number.precision(.fractionLength(0))) Hz"))
            .accessibilityValue(Text("\(level, format: .number.precision(.fractionLength(1))) dB"))
            .accessibilityAdjustableAction { move(band.id, to: band.frequency, level: level + ($0 == .increment ? 1 : -1)) }
    }

    private func move(_ id: UUID, to frequency: Double, level: Double) {
        guard let i = tone.bands.firstIndex(where: { $0.id == id }) else { return }
        var p = tone
        p.bands[i].frequency = frequency
        p.bands[i] = Curve.fit(band: i, in: p.bands, to: level)
        p.bands[i].gain = (p.bands[i].gain * 10).rounded() / 10
        p.bands[i].q = (p.bands[i].q * 100).rounded() / 100
        onChange(p)
    }

    private func axis(_ w: CGFloat) -> Axis { Axis(width: w, leading: Look.inset, trailing: Look.inset) }
    private func y(_ g: Double, _ h: CGFloat, _ range: Double) -> CGFloat { h / 2 - CGFloat(min(max(g / range, -1), 1)) * h / 2 }
    private func g(_ y: CGFloat, _ h: CGFloat, _ range: Double) -> Double { min(max(Double((h / 2 - y) / (h / 2)) * range, -range), range) }
}

struct BandControls: View {
    let tone: Preset
    let band: Band
    @Binding var selected: UUID?
    let onChange: (Preset) -> Void

    private static let shapes: [(FilterKind, String)] = [(.peak, "Bell"), (.lowShelf, "Low shelf"), (.highShelf, "High shelf"),
                                                         (.lowCut, "Low cut"), (.highCut, "High cut"), (.notch, "Notch")]
    private static let channels: [(Channel, String)] = [(.both, "Both"), (.left, "Left"), (.right, "Right")]

    var body: some View {
        VStack(alignment: .leading, spacing: Look.apart) {
            numbers
            HStack(spacing: 0) {
                ForEach(Self.shapes, id: \.0) { kind, name in
                    let isChosen = kind == band.kind
                    Button { binding(\.kind).wrappedValue = kind } label: {
                        ResponseMark(bands: [Band(kind: kind, frequency: 630, gain: 10, q: kind == .peak || kind == .notch ? 0.8 : 0.7)], range: 12,
                                     color: isChosen ? .signal : .ink, line: isChosen ? 3 : 1.5, middle: kind.hasGain ? 0.8 : 0.25)
                            .frame(width: 32, height: 24).frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .buttonStyle(Press()).help(name).accessibilityLabel(name).accessibilityAddTraits(isChosen ? .isSelected : [])
                }
            }
            HStack(spacing: Look.apart) {
                ForEach(Self.channels, id: \.0) { channel, name in
                    let isChosen = channel == band.channel
                    Button(name) { binding(\.channel).wrappedValue = channel }.buttonStyle(Word(chosen: isChosen)).accessibilityAddTraits(isChosen ? .isSelected : [])
                }
                Spacer(minLength: 0)
                Button("Remove") {
                    selected = nil
                    tone.removing(band.id, onChange)
                }
                .buttonStyle(Word(quiet: true)).accessibilityLabel("Remove point")
            }
        }
    }

    private var numbers: some View {
        HStack(alignment: .firstTextBaseline, spacing: Look.near) {
            field("Hz", limited(\.frequency, 20...20000), format: .number.precision(.fractionLength(0)))
            if band.kind.hasGain { field("dB", limited(\.gain, -Preset.gainLimit...Preset.gainLimit), format: .number.precision(.fractionLength(1)).sign(strategy: .always(includingZero: false))) }
            field("Q", limited(\.q, 0.1...20), format: .number.precision(.fractionLength(2)))
        }
    }

    private func field(_ unit: String, _ value: Binding<Double>, format: FloatingPointFormatStyle<Double>) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            TextField(unit, value: value, format: TypedNumber(style: format, grouped: unit == "Hz")).textFieldStyle(.plain).font(.otho(.lead))
            Text(unit).font(.otho(.small)).foregroundStyle(Color.soft).accessibilityHidden(true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func binding<T>(_ key: WritableKeyPath<Band, T>) -> Binding<T> {
        Binding(get: { band[keyPath: key] }, set: { value in
            guard let i = tone.bands.firstIndex(where: { $0.id == band.id }) else { return }
            var p = tone
            p.bands[i][keyPath: key] = value
            withAnimation(Motion.swing) { onChange(p) }
        })
    }

    private func limited(_ key: WritableKeyPath<Band, Double>, _ range: ClosedRange<Double>) -> Binding<Double> {
        let raw = binding(key)
        return Binding(get: { raw.wrappedValue }, set: { raw.wrappedValue = min(max($0, range.lowerBound), range.upperBound) })
    }
}

/// Shown the way the Mac writes numbers, read whichever way they are typed.
private struct TypedNumber: ParseableFormatStyle {
    let style: FloatingPointFormatStyle<Double>
    let grouped: Bool

    struct Strategy: ParseStrategy {
        let grouped: Bool
        func parse(_ text: String) throws -> Double {
            guard let value = NumberEntry.parse(text, grouped: grouped) else { throw CocoaError(.formatting) }
            return value
        }
    }

    var parseStrategy: Strategy { Strategy(grouped: grouped) }
    func format(_ value: Double) -> String { style.format(value) }
}

private extension Curve {
    static func level(band id: UUID, in bands: [Band]) -> Double { bands.firstIndex { $0.id == id }.map { level(band: $0, in: bands) } ?? 0 }
}

@MainActor private extension Preset {
    /// A new point on the curve as it is, so nothing is heard until it moves.
    func adding(at frequency: Double, _ onChange: (Preset) -> Void) -> UUID {
        let band = Band(kind: .peak, frequency: frequency, gain: 0, q: 1)
        var p = self
        p.bands.append(band)
        withAnimation(Motion.swing) { onChange(p) }
        return band.id
    }

    func removing(_ id: UUID, _ onChange: (Preset) -> Void) {
        var p = self
        p.bands.removeAll { $0.id == id }
        withAnimation(Motion.swing) { onChange(p) }
    }
}

private struct Plus: Shape {
    func path(in r: CGRect) -> Path {
        Path { $0.move(to: .init(x: r.midX, y: r.minY)); $0.addLine(to: .init(x: r.midX, y: r.maxY)); $0.move(to: .init(x: r.minX, y: r.midY)); $0.addLine(to: .init(x: r.maxX, y: r.midY)) }
    }
}

/// Shows the new point's place on the curve while the pointer is on it.
struct AddPointButton: View {
    let tone: Preset
    @Binding var selected: UUID?
    @Binding var isAdding: Bool
    let onChange: (Preset) -> Void

    var body: some View {
        if tone.bands.count < Preset.maxBands {
            Button("Add point") {
                isAdding = false
                selected = tone.adding(at: Curve.openFrequency(among: tone.bands), onChange)
            }
            .buttonStyle(Word())
            .frame(minHeight: 28)
            .onHover { isAdding = $0 }
            .onDisappear { isAdding = false }
        }
    }
}

/// The preset being named: the sound that is on, in the head, or a new one, in its place among the sounds.
enum Naming { case current, new }

/// The preset's name, the curve, and the numbers of the selected band.
struct ToneEditor: View {
    @EnvironmentObject var store: Store
    let tone: Preset
    var foundation: [Band] = []
    var live: DSP?
    var isDimmed = false
    var height: CGFloat = 232
    @Binding var selected: UUID?
    /// True while the sounds are laid out under the name. They stay while a band is selected, so the curve never moves under the pointer.
    @Binding var picking: Bool
    var onImport: (() -> Void)?
    /// Set for the master curve, which adds its head and words.
    var naming: Binding<Naming?>?
    @State var isAdding = false
    let onChange: (Preset) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: Look.apart * 0.75) {
                if let naming {
                    EqualizerButton()
                    if naming.wrappedValue == .current { PresetName(tone: tone, naming: naming) } else { title(naming) }
                } else {
                    menu
                    Spacer(minLength: 0)
                    AddPointButton(tone: tone, selected: $selected, isAdding: $isAdding, onChange: onChange)
                }
            }
            .padding(.horizontal, Look.inset)
            if picking {
                SoundPicker(tone: tone, onImport: onImport, naming: naming) { next in
                    // The curve swings over to the new sound.
                    withAnimation(Motion.swing) { onChange(next.following(tone)) }
                    selected = nil
                }
                // Its room comes and goes in one piece: a gap that grew would send the window a new height at every step.
                .padding(.horizontal, Look.inset).padding(.top, Look.apart).padding(.bottom, Look.apart - Look.near)
                .transition(Motion.opening)
            }
            CurveEditor(tone: tone, foundation: foundation, live: live, isDimmed: isDimmed, selected: $selected, isAdding: isAdding, onChange: onChange)
                .frame(height: height).padding(.top, Look.near)
            if let band = tone.bands.first(where: { $0.id == selected }) {
                BandControls(tone: tone, band: band, selected: $selected, onChange: onChange).padding(.horizontal, Look.inset).padding(.top, Look.apart)
                    .transition(Motion.opening)
            }
        }
    }

    private func title(_ naming: Binding<Naming?>) -> some View {
        VStack(alignment: .leading, spacing: Look.tight) {
            menu
            HStack(spacing: Look.apart) {
                CompareButton()
                Button("Save") { naming.wrappedValue = .current }.buttonStyle(Word()).accessibilityLabel("Save as preset")
                Spacer(minLength: 0)
                AddPointButton(tone: tone, selected: $selected, isAdding: $isAdding, onChange: onChange)
            }
        }
    }

    /// A dot at the top of the name's last letter: the sound was changed. It is part of the text, so it follows the name onto a second line.
    private func mark(over step: Font.Step) -> Text {
        Text("\u{202F}").font(.system(size: step.rawValue * 0.4))
            + Text(Image(systemName: "circle.fill")).font(.system(size: step.rawValue * 0.24)).baselineOffset(step.rawValue * 0.56)
            .foregroundStyle(store.settings.enabled ? Color.signal : .soft)
    }

    /// The sound's name, which opens the others.
    private var menu: some View {
        let isMain = naming != nil, isEdited = store.isEdited(tone), step: Font.Step = isMain ? .display : .lead
        return Button {
            picking.toggle()
        } label: {
            HStack(spacing: Look.tight) {
                // Only the panel's own sound may take a second line.
                (Text(tone.name) + (isEdited ? mark(over: step) : Text(""))).font(.otho(step, bold: true)).lineLimit(isMain ? 2 : 1).minimumScaleFactor(isMain ? 0.7 : 1).multilineTextAlignment(.leading)
                    .turns(with: tone.name)
                Image(systemName: "chevron.down").font(.system(size: 11, weight: .semibold)).foregroundStyle(Color.soft)
                    .rotationEffect(.degrees(picking ? 180 : 0)).accessibilityHidden(true)
            }
        }
        .buttonStyle(Press()).help(isEdited ? "Edited" : "").accessibilityLabel("Sound: \(tone.name)\(isEdited ? ", edited" : "")").accessibilityHint(picking ? "Closes the sounds" : "Shows the sounds")
    }
}

private struct PresetName: View {
    @EnvironmentObject var store: Store
    let tone: Preset
    @Binding var naming: Naming?
    @State private var name = ""
    @FocusState private var isFocused: Bool

    private var isBlank: Bool { name.allSatisfy(\.isWhitespace) }

    var body: some View {
        VStack(alignment: .leading, spacing: Look.tight) {
            // The name's own line holds the height, so the panel stays put while it is typed.
            Text(" ").font(.otho(.display, bold: true)).frame(maxWidth: .infinity)
                .overlay {
                    TextField("Preset name", text: $name).textFieldStyle(.plain).font(.otho(.display, bold: true)).onSubmit(commit)
                        .focused($isFocused).task { name = tone.name; isFocused = true }
                }
                .overlay(alignment: .bottom) { Color.ink.frame(height: 1) }
            HStack(spacing: Look.apart) {
                Button("Save", action: commit).buttonStyle(Word(chosen: true)).disabled(isBlank)
                Button("Cancel") { naming = nil }.buttonStyle(Word(quiet: true))
            }
            .frame(height: 28)
        }
    }

    private func commit() {
        guard !isBlank else { return }
        store.savePreset(as: name)
        naming = nil
    }
}

/// Every sound as the form it makes. It stays open while sounds are tried, and the curve below follows each one.
struct SoundPicker: View {
    @EnvironmentObject var store: Store
    let tone: Preset
    var onImport: (() -> Void)?
    /// Set where a preset can be added.
    var naming: Binding<Naming?>?
    let onPick: (Preset) -> Void

    private var saved: [Preset] { store.settings.presets }

    var body: some View {
        VStack(alignment: .leading, spacing: Look.apart) {
            // A saved sound takes the place of a built-in one with its name.
            grid(Preset.builtIn.filter { sound in !saved.contains { $0.name == sound.name } })
            if !saved.isEmpty || naming != nil { grid(saved, adds: naming) }
            HStack(spacing: Look.apart) {
                if let onImport { Button("Import file…", action: onImport) }
                Button("Export…") { store.exportPreset(tone) }
                Spacer(minLength: 0)
                if saved.contains(where: { $0.name == tone.name }) {
                    Button("Delete") { store.deletePreset(tone.name) }.accessibilityLabel("Delete \(tone.name)")
                }
            }
            .buttonStyle(Word(quiet: true))
        }
        // Closing the sounds puts a half-typed name away too.
        .onDisappear { if naming?.wrappedValue == .new { naming?.wrappedValue = nil } }
    }

    private func grid(_ sounds: [Preset], adds naming: Binding<Naming?>? = nil) -> some View {
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: Look.near, alignment: .topLeading), count: 3), alignment: .leading, spacing: Look.apart) {
            ForEach(Array(sounds.enumerated()), id: \.element.name) { i, sound in
                SoundTile(sound: sound, order: i, isChosen: sound.name == tone.name) { onPick(sound) }
                    .transition(.opacity)
            }
            if let naming { NewPresetTile(tone: tone, order: sounds.count, naming: naming) }
        }
    }
}

/// Keeps the sound that is on as a preset of its own. The plus turns into that sound's form, and its name is typed under it.
private struct NewPresetTile: View {
    @EnvironmentObject var store: Store
    let tone: Preset
    let order: Int
    @Binding var naming: Naming?
    @State private var name = ""
    @State private var isOver = false
    @State private var isUp = false
    @FocusState private var isFocused: Bool

    private var isBlank: Bool { name.allSatisfy(\.isWhitespace) }

    var body: some View {
        Group {
            if naming == .new { field } else { plus }
        }
        .transition(.opacity)
    }

    private var plus: some View {
        Button { naming = .new } label: {
            VStack(alignment: .leading, spacing: Look.tight) {
                Plus().stroke(isOver ? Color.ink : .soft, style: .init(lineWidth: 2, lineCap: .round)).aspectRatio(1, contentMode: .fit)
                    .padding(.vertical, Look.near).frame(height: 48).grows(isUp, order: order)
                Text("New preset").font(.otho(.body)).lineLimit(2).multilineTextAlignment(.leading)
            }
            .frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { isOver = $0 }
        .onAppear { isUp = true }
        .animation(Motion.quick, value: isOver)
    }

    private var field: some View {
        VStack(alignment: .leading, spacing: Look.tight) {
            ResponseMark(bands: tone.bands, range: 10, color: .signal, line: 0, blur: 6, isForm: true).frame(height: 48)
            TextField("Name", text: $name).textFieldStyle(.plain).font(.otho(.body, bold: true)).onSubmit(commit)
                .focused($isFocused).task { name = ""; isFocused = true }.onExitCommand { naming = nil }
                .accessibilityLabel("Preset name")
                .overlay(alignment: .bottom) { Color.ink.frame(height: 1).offset(y: 3) }
            HStack(spacing: Look.near) {
                Button("Save", action: commit).buttonStyle(Word(chosen: true)).disabled(isBlank)
                Button("Cancel") { naming = nil }.buttonStyle(Word(quiet: true))
            }
            .fixedSize().frame(minHeight: 28)
        }
    }

    private func commit() {
        guard !isBlank else { return }
        store.addPreset(named: name)
        naming = nil
    }
}

private struct SoundTile: View {
    let sound: Preset
    let order: Int
    let isChosen: Bool
    let pick: () -> Void
    @State private var isOver = false
    @State private var isUp = false

    var body: some View {
        Button(action: pick) {
            VStack(alignment: .leading, spacing: Look.tight) {
                ResponseMark(bands: sound.bands, range: 10, color: isChosen ? .signal : isOver ? .ink : .off, line: 0, blur: 6, isForm: true)
                    .frame(height: 48).grows(isUp, order: order)
                Text(sound.name).font(.otho(.body, bold: isChosen)).foregroundStyle(isChosen ? Color.signal : .ink)
                    .lineLimit(2).lineSpacing(3).multilineTextAlignment(.leading)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { isOver = $0 }
        .onAppear { isUp = true }
        .animation(Motion.quick, value: isOver)
        .accessibilityLabel(sound.name).accessibilityAddTraits(isChosen ? .isSelected : [])
    }
}
