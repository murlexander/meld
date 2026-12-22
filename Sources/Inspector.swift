import SwiftUI
import AppKit

// Explicit alias avoids the SDK's new State macro with command-line toolchains.
private typealias InspectorState<Value> = SwiftUI.State<Value>

enum InspectorTab: String, CaseIterable, Identifiable {
    case adjust, canvas, layer
    var id: String { rawValue }
    var label: String { rawValue.capitalized }
}

/// Refine's right side: the four quick controls, the whole canvas, or the selected layer.
struct Inspector: View {
    @Bindable var studio: Studio
    var editingName: FocusState<Bool>.Binding
    var body: some View {
        VStack(spacing: 0) {
            Picker("Inspector", selection: $studio.tab) {
                ForEach(InspectorTab.allCases) { Text($0.label).tag($0).accessibilityIdentifier("tab-\($0.rawValue)") }
            }.pickerStyle(.segmented).labelsHidden().controlSize(.large).tint(.meldFill)
                .accessibilityIdentifier("tabs").padding(16)
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    switch studio.tab {
                    case .adjust: AdjustControls(studio: studio)
                    case .canvas: CanvasControls(studio: studio)
                    case .layer: LayerControls(studio: studio, editingName: editingName)
                    }
                }.buttonStyle(.bordered).padding(.horizontal, 18).padding(.bottom, 18)
            }.id(studio.tab)
        }
    }
}

private struct AdjustControls: View {
    var studio: Studio
    var body: some View {
        dial("Distortion", "distortion", studio.refinement.distortion, 0...1.75)
        dial("Pattern amount", "pattern", studio.refinement.pattern, 0...1.5)
        dial("Colour", "colour", studio.refinement.colour, 0...2)
        studio.dial("Contrast", \.contrast, "contrast", 0.5...1.5)
        Button("Reset to Original") { studio.resetActiveTrial() }.disabled(!studio.canReset)
            .accessibilityIdentifier("reset-to-original")
        Divider()
        VStack(alignment: .leading, spacing: 8) {
            GroupTitle("View")
            Picker("View", selection: Binding(get: { studio.study }, set: { studio.setStudy($0) })) {
                ForEach(Study.allCases) { Text($0.rawValue).tag($0) }
            }.pickerStyle(.segmented).labelsHidden().tint(.meldFill).accessibilityIdentifier("view")
                .help("Values shows greyscale, and Notan three values: dark, middle and light. Exports stay in colour.")
        }
        if !studio.palette.isEmpty { palette }
    }
    private func dial(_ name: String, _ key: String, _ value: Double, _ range: ClosedRange<Double>) -> some View {
        Dial(name: name, key: key, value: Binding(get: { value }, set: { studio.setRefinement(key, value: $0) }), range: range, resetValue: 1)
    }
    private var palette: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                GroupTitle("Palette")
                Spacer()
                Button("Copy All") { studio.copyPalette() }.controlSize(.small)
                    .help("Copy all colours as hex values").accessibilityLabel("Copy All Colours").accessibilityIdentifier("copy-palette")
            }
            HStack(spacing: 6) {
                ForEach(Array(studio.palette.enumerated()), id: \.offset) { i, ink in
                    Button { studio.copyColour(ink) } label: {
                        RoundedRectangle(cornerRadius: 5).fill(ink.color)
                            .overlay { RoundedRectangle(cornerRadius: 5).strokeBorder(.separator) }
                            .frame(height: 30)
                    }.buttonStyle(.plain).help("Copy \(ink.hex)").accessibilityLabel("Copy \(ink.hex)").accessibilityIdentifier("palette-\(i + 1)")
                }
            }
        }
    }
}

private struct CanvasControls: View {
    var studio: Studio
    @InspectorState private var open: Set<CanvasGroup> = []
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            GroupTitle("Format")
            Picker("Format", selection: Binding(get: { studio.art.aspect }, set: { value in studio.change("aspect") { $0.aspect = value } })) {
                ForEach(Artwork.aspects, id: \.self) { Text($0).tag($0) }
            }.pickerStyle(.segmented).labelsHidden().tint(.meldFill).accessibilityIdentifier("format")
        }
        ForEach(CanvasGroup.allCases, id: \.self) { group in
            Divider()
            DisclosureGroup(isExpanded: Binding(get: { open.contains(group) }, set: { set(group, $0) })) {
                VStack(alignment: .leading, spacing: 16) {
                    switch group {
                    case .structure: structure
                    case .distortion: distortion
                    case .colour: colour
                    case .mirror: mirror
                    case .blur: blur
                    }
                }.padding(.top, 12)
            } label: {
                GroupTitle(group.rawValue).frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
                    .onTapGesture { set(group, !open.contains(group)) }
                    .accessibilityIdentifier("group-\(group)") // On the whole group it would replace those of its controls.
            }
        }
        .onAppear(perform: openUsed)
        .onChange(of: studio.activeTrialID) { _, _ in openUsed() }
        Divider()
        Button("Remove All Effects") {
            studio.change("reset-warp") { $0.warp = Warp(); $0.effects = Effects(); $0.structure = Structure() }
        }.help("Leaves only the layers").accessibilityIdentifier("remove-all-effects")
    }
    private func set(_ group: CanvasGroup, _ shown: Bool) { if shown { open.insert(group) } else { open.remove(group) } }
    private func openUsed() { open = Set(CanvasGroup.allCases.filter { $0.inUse(studio.art) }) }

    /// Halftone, slits or mosaic. Sizes read as a count across the long edge.
    @ViewBuilder private var structure: some View {
        let kind = studio.art.structure.kind
        Row("Type") {
            Picker("Structure type", selection: Binding(get: { kind }, set: { kind in
                let palette = studio.palette
                studio.change("structure") { if $0.structure.kind != kind { $0.structure = .starting(kind, palette: palette) } }
            })) { ForEach(StructureKind.allCases, id: \.self) { Text($0.label).tag($0) } }.accessibilityIdentifier("structure")
        }
        if kind != .none {
            Dial(name: kind == .slits ? "Strips across" : "Cells across", key: "structure-cell",
                 value: Binding(get: { 1 / max(0.001, studio.art.structure.cell) }, set: { v in studio.change("structure-cell") { $0.structure.cell = 1 / v } }),
                 range: 10...80, resetValue: 1 / max(0.001, studio.art.resetValue(\Structure.cell, generated: studio.activeTrial?.original)), format: .number)
        }
        switch kind {
        case .none: EmptyView()
        case .halftone:
            studio.dial("Strength", \.amount, "structure-amount", 0...1)
            Row("Lines instead of dots") {
                Toggle("Lines instead of dots", isOn: Binding(get: { studio.art.structure.lines }, set: { v in studio.change("structure-lines") { $0.structure.lines = v } }))
                    .toggleStyle(.switch).controlSize(.small).tint(.meldFill).accessibilityIdentifier("structure-lines")
            }
        case .slits: studio.dial("Reach", \.reach, "structure-reach", 0...0.5)
        case .mosaic: studio.dial("Cell width", \.squeeze, "structure-squeeze", 0.2...1)
        }
        if kind != .none { studio.dial("Angle", \Structure.angle, "structure-angle", -90...90, .degrees) }
        if kind == .halftone && studio.art.structure.inks.count == 2 {
            ForEach(Array(["Ink", "Paper"].enumerated()), id: \.element) { i, name in
                ColourRow(name, id: "structure-\(name.lowercased())", Binding(get: { studio.art.structure.inks.count == 2 ? studio.art.structure.inks[i] : Ink(0, 0, 0) },
                                                                              set: { v in studio.change("structure-ink-\(i)") { if $0.structure.inks.count == 2 { $0.structure.inks[i] = v } } }))
            }
        }
    }
    @ViewBuilder private var distortion: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Set the distortion to").foregroundStyle(.secondary)
            HStack(spacing: 6) {
                ForEach(["Flow", "Vortex", "Blocks"], id: \.self) { name in
                    Button { studio.preset(name) } label: { Text(name).frame(maxWidth: .infinity) }
                        .help("Replace the distortion with \(name)").accessibilityIdentifier("distort-\(name.lowercased())")
                }
            }
        }
        studio.dial("Wave", \.wave, "wave", 0...1)
        studio.dial("Wave frequency", \.wavelength, "wavelength", 1...12, .decimal)
        studio.dial("Twist", \.twist, "twist", -5...5, .decimal)
        studio.dial("Bulge", \.bulge, "bulge", -0.9...0.9)
        if studio.hasWarpCentre {
            Text("Drag on the picture to move the centre of the twist and bulge.").font(.callout).foregroundStyle(.secondary)
        }
        studio.dial("Pixelate", \.pixel, "pixel", 0...1)
    }
    @ViewBuilder private var colour: some View {
        let effects = studio.art.effects
        studio.dial("Saturation", \.saturation, "saturation", 0...2)
        studio.dial("Contrast", \.contrast, "contrast", 0.5...1.5)
        ColourRow("Canvas colour", id: "canvas-colour", Binding(get: { studio.art.background }, set: { v in studio.change("background") { $0.background = v } }))
        Row("Recolour") {
            Picker("Recolour", selection: Binding(get: { effects.colour }, set: { kind in
                let palette = studio.palette
                studio.change("colour-treatment") { a in
                    a.effects.colour = kind
                    if kind != .none && a.effects.colourMix < 0.01 { a.effects.colourMix = 1 }
                    if (kind == .gradientMap || kind == .paletteSwap) && a.effects.colours.count < 2 {
                        a.effects.colours = palette.count >= 3 ? [palette.first!, palette[palette.count / 2], palette.last!] : [Ink(0.1, 0.12, 0.16), Ink(0.93, 0.9, 0.82)]
                    }
                    if kind == .hue && a.effects.hue == 0 { a.effects.hue = Effects.startingHue }
                }
            })) { ForEach(ColourTreatment.allCases, id: \.self) { Text($0.label).tag($0) } }.accessibilityIdentifier("recolour")
        }
        if effects.colour != .none { studio.dial("Strength", \.colourMix, "colour-mix", 0...1) }
        switch effects.colour {
        case .gradientMap, .paletteSwap:
            // Shown, not edited.
            HStack(spacing: 4) {
                ForEach(Array(effects.colours.enumerated()), id: \.offset) { _, ink in
                    RoundedRectangle(cornerRadius: 3).fill(ink.color).frame(height: 16)
                        .overlay { RoundedRectangle(cornerRadius: 3).strokeBorder(.separator) }.help(ink.hex)
                }
            }.accessibilityElement().accessibilityLabel("Recolour colours").accessibilityValue(effects.colours.map(\.hex).joined(separator: ", "))
        case .posterize:
            CountRow("Value bands", id: "levels", text: "\(effects.levels)", value: Binding(get: { studio.art.effects.levels }, set: { v in studio.change("levels") { $0.effects.levels = v } }), range: 2...8)
        case .hue: studio.dial("Hue shift", \.hue, "hue", -180...180, .degrees)
        case .none: EmptyView()
        }
    }
    @ViewBuilder private var mirror: some View {
        let symmetry = studio.art.effects.symmetry
        Row("Direction") {
            Picker("Mirror direction", selection: Binding(get: { symmetry }, set: { v in studio.change("symmetry") { $0.effects.symmetry = v } })) {
                ForEach(Symmetry.allCases, id: \.self) { Text($0.label).tag($0) }
            }.accessibilityIdentifier("mirror")
        }
        if symmetry == .vertical || symmetry == .both { studio.dial("Mirror across", \.splitX, "split-x", 0.25...0.75) }
        if symmetry == .horizontal || symmetry == .both { studio.dial("Mirror down", \.splitY, "split-y", 0.25...0.75) }
    }
    @ViewBuilder private var blur: some View {
        let kind = studio.art.effects.blur
        Row("Blur") {
            Picker("Blur", selection: Binding(get: { kind }, set: { kind in
                studio.change("blur") { a in
                    a.effects.blur = kind
                    if kind != .none && a.effects.blurAmount < 0.001 { (a.effects.blurAmount, a.effects.blurMix) = Effects.startingBlur }
                }
            })) { ForEach(BlurKind.allCases, id: \.self) { Text($0.label).tag($0) } }.accessibilityIdentifier("blur")
        }
        if kind != .none {
            studio.dial("Blur length", \.blurAmount, "blur-amount", 0...0.1)
            studio.dial("Blur mix", \.blurMix, "blur-mix", 0...1)
            if kind == .motion { studio.dial("Blur angle", \.blurAngle, "blur-angle", -90...90, .degrees) }
        }
        studio.dial("Grain", \.grain, "grain", 0...0.3)
    }
}

private struct LayerControls: View {
    var studio: Studio
    var editingName: FocusState<Bool>.Binding
    var body: some View {
        if let layer = studio.current {
            TextField("Layer name", text: Binding(get: { studio.current?.name ?? "" }, set: { value in studio.updateLayer("name") { $0.name = value } }))
                .textFieldStyle(.roundedBorder).focused(editingName).accessibilityLabel("Layer Name").accessibilityIdentifier("layer-name")
            Row("Blend") {
                Picker("Blend", selection: Binding(get: { studio.current?.blend ?? .normal }, set: { value in studio.updateLayer("blend") { $0.blend = value } })) {
                    ForEach(Blend.allCases, id: \.self) { Text($0.label).tag($0) }
                }.accessibilityIdentifier("blend")
            }
            studio.dial("Opacity", \.opacity, "opacity", 0...1)
            if layer.material == .image { mask(layer) } else {
                Divider()
                Row("Pattern") {
                    Picker("Pattern", selection: Binding(get: { studio.current?.material ?? .stripes }, set: { v in studio.updateLayer("material") { $0.material = v } })) {
                        ForEach(Material.allCases.filter { $0 != .image }, id: \.self) { Text($0.label).tag($0) }
                    }.accessibilityIdentifier("pattern")
                }
                ColourRow("Ink", id: "ink", Binding(get: { studio.current?.ink ?? Ink(0, 0, 0) }, set: { v in studio.updateLayer("ink") { $0.ink = v } }))
                ColourRow("Paper", id: "paper", Binding(get: { studio.current?.paper ?? Ink(1, 1, 1) }, set: { v in studio.updateLayer("paper") { $0.paper = v } }))
                studio.dial("Repeat", \.frequency, "repeat", 2...60, .number)
            }
            Divider()
            DisclosureGroup {
                VStack(alignment: .leading, spacing: 16) {
                    studio.dial("Scale", \.scale, "scale", 0.1...3)
                    studio.dial("Rotate", \.rotation, "rotation", -180...180, .degrees)
                    studio.dial("Horizontal", \.x, "x", -0.75...0.75)
                    studio.dial("Vertical", \.y, "y", -0.75...0.75)
                    if layer.material == .image {
                        studio.dial("Stretch", \.stretch, "stretch", 1...Refinement.maximumStretch)
                        if layer.stretch > 1.001 { studio.dial("Stretch angle", \.stretchAngle, "stretch-angle", -90...90, .degrees) }
                        CountRow("Mirrored tiles", id: "tiles", text: layer.tiles == 1 ? "Off" : "\(layer.tiles)",
                                 value: Binding(get: { studio.current?.tiles ?? 1 }, set: { value in studio.updateLayer("tiles") { $0.tiles = value } }), range: 1...8)
                    }
                    Button("Reset Placement") { studio.resetPlacement() }.accessibilityIdentifier("reset-placement")
                }.padding(.top, 12)
            } label: { GroupTitle("Placement").accessibilityIdentifier("group-placement") }
        } else {
            Text("Select a layer in the sidebar, or add images or a pattern there.").foregroundStyle(.secondary)
        }
    }
    /// Where an image layer shows. The radial centre is shown, not edited.
    @ViewBuilder private func mask(_ layer: Layer) -> some View {
        Row("Mask") {
            Picker("Mask", selection: Binding(get: { layer.mask }, set: { kind in
                studio.updateLayer("mask") { l in
                    guard l.mask != kind else { return }
                    l.mask = kind; l.maskPosition = kind.startingPosition
                }
            })) { ForEach(MaskKind.allCases, id: \.self) { Text($0.label).tag($0) } }.accessibilityIdentifier("mask")
        }
        switch layer.mask {
        case .none: EmptyView()
        case .bright, .dark: studio.dial("Threshold", \.maskPosition, "mask-position", 0...1)
        case .linear: studio.dial("Fade position", \.maskPosition, "mask-position", -0.5...0.5)
        case .radial: studio.dial("Radius", \.maskPosition, "mask-position", 0.05...0.8)
        }
        if layer.mask != .none { studio.dial("Softness", \.maskSoftness, "mask-softness", 0.01...0.5) }
        if layer.mask == .linear { studio.dial("Fade angle", \.maskAngle, "mask-angle", -180...180, .degrees) }
        if layer.mask == .radial {
            Text("Centre \(Int(layer.maskX * 100))% across, \(Int(layer.maskY * 100))% down").font(.callout).foregroundStyle(.secondary)
        }
    }
}

// MARK: Rows

/// Label at the left, control at the right.
private struct Row<Content: View>: View {
    let label: String
    @ViewBuilder let content: Content
    init(_ label: String, @ViewBuilder content: () -> Content) { self.label = label; self.content = content() }
    var body: some View {
        HStack {
            Text(label).accessibilityHidden(true) // The control has its own name.
            Spacer(minLength: 8)
            content.labelsHidden().fixedSize()
        }
    }
}
private struct ColourRow: View {
    let label: String, id: String
    @Binding var ink: Ink
    init(_ label: String, id: String, _ ink: Binding<Ink>) { self.label = label; self.id = id; _ink = ink }
    var body: some View {
        Row(label) {
            ColorPicker(label, selection: Binding(get: { ink.color }, set: { ink = Ink($0) }), supportsOpacity: false)
                .accessibilityIdentifier(id)
        }
    }
}
private struct CountRow: View {
    let label: String, id: String, text: String
    @Binding var value: Int
    let range: ClosedRange<Int>
    init(_ label: String, id: String, text: String, value: Binding<Int>, range: ClosedRange<Int>) {
        self.label = label; self.id = id; self.text = text; _value = value; self.range = range
    }
    var body: some View {
        Row(label) {
            HStack(spacing: 6) {
                Text(text).foregroundStyle(.secondary).monospacedDigit().accessibilityHidden(true)
                Stepper(label, value: $value, in: range).accessibilityValue(text).accessibilityIdentifier(id)
            }
        }
    }
}
struct GroupTitle: View {
    let text: String
    init(_ text: String) { self.text = text }
    var body: some View { Text(text).font(.headline).accessibilityAddTraits(.isHeader) }
}

/// A named slider with its value. Double-click, or the Reset action, returns it to `resetValue`.
struct Dial: View {
    enum Format {
        case percent, number, decimal, degrees
        func text(_ value: Double) -> String {
            switch self {
            case .percent: return "\(Int((value * 100).rounded()))%"
            case .number: return "\(Int(value.rounded()))"
            case .decimal: return String(format: "%.1f", value)
            case .degrees: return "\(Int(value.rounded()))°"
            }
        }
    }
    let name: String, key: String
    @Binding var value: Double
    let range: ClosedRange<Double>
    let resetValue: Double
    var format = Format.percent
    var body: some View {
        VStack(spacing: 5) {
            HStack { Text(name); Spacer(); Text(format.text(value)).foregroundStyle(.secondary).monospacedDigit() }.accessibilityHidden(true)
            ResettableSlider(value: $value, range: range, label: name, identifier: "slider-\(key)", reset: { value = resetValue }, valueDescription: format.text(value))
                .accessibilityAction(named: "Reset") { value = resetValue }
        }
    }
}
private extension Studio {
    func dial(_ name: String, _ path: WritableKeyPath<Warp, Double>, _ key: String, _ range: ClosedRange<Double>, _ format: Dial.Format = .percent) -> Dial {
        Dial(name: name, key: key, value: Binding(get: { self.art.warp[keyPath: path] }, set: { v in self.change(key) { $0.warp[keyPath: path] = v } }),
             range: range, resetValue: art.resetValue(path, generated: activeTrial?.original), format: format)
    }
    func dial(_ name: String, _ path: WritableKeyPath<Effects, Double>, _ key: String, _ range: ClosedRange<Double>, _ format: Dial.Format = .percent) -> Dial {
        Dial(name: name, key: key, value: Binding(get: { self.art.effects[keyPath: path] }, set: { v in self.change(key) { $0.effects[keyPath: path] = v } }),
             range: range, resetValue: art.resetValue(path, generated: activeTrial?.original), format: format)
    }
    func dial(_ name: String, _ path: WritableKeyPath<Structure, Double>, _ key: String, _ range: ClosedRange<Double>, _ format: Dial.Format = .percent) -> Dial {
        Dial(name: name, key: key, value: Binding(get: { self.art.structure[keyPath: path] }, set: { v in self.change(key) { $0.structure[keyPath: path] = v } }),
             range: range, resetValue: art.resetValue(path, generated: activeTrial?.original), format: format)
    }
    func dial(_ name: String, _ path: WritableKeyPath<Layer, Double>, _ key: String, _ range: ClosedRange<Double>, _ format: Dial.Format = .percent) -> Dial {
        Dial(name: name, key: key, value: Binding(get: { self.current?[keyPath: path] ?? 0 }, set: { v in self.updateLayer(key) { $0[keyPath: path] = v } }),
             range: range, resetValue: current.map { art.resetValue(path, of: $0, generated: activeTrial?.original) } ?? 0, format: format)
    }
}
