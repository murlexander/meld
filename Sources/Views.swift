import SwiftUI
import AppKit

// Explicit alias avoids the SDK's new State macro with command-line toolchains.
private typealias ViewState<Value> = SwiftUI.State<Value>

struct StudioView: View {
    var studio: Studio
    var body: some View {
        Group {
            switch studio.stage {
            case .material: StartView(studio: studio)
            case .previews: TrialsView(studio: studio)
            case .refine: RefinementView(studio: studio)
            }
        }.frame(minWidth: 1050, minHeight: 700)
            .tint(.meldAccent).accentColor(.meldAccent)
            .alert("Meld", isPresented: Binding(get: { studio.error != nil }, set: { if !$0 { studio.error = nil } })) {
                Button("OK") { studio.error = nil }
            } message: { Text(studio.error ?? "") }
    }
}

struct RefinementView: View {
    @Bindable var studio: Studio
    @ViewState private var dropTarget = false
    @ViewState private var statusHint: String?
    @FocusState private var editingName: Bool
    var body: some View {
        NavigationSplitView(columnVisibility: Binding(get: { studio.layersShown ? .all : .detailOnly }, set: { studio.layersShown = $0 != .detailOnly })) {
            sidebar.navigationSplitViewColumnWidth(min: 235, ideal: 250, max: 290)
        } detail: {
            canvas.background {
                RefinementToolbar(studio: studio, editingName: editingName).equatable()
            }
        }
        .navigationSplitViewStyle(.balanced)
        // Let the native sidebar and inspector own their full-height material.
        // Writable bindings also track a collapse by dragging the divider.
        .inspector(isPresented: $studio.inspectorShown) {
            Inspector(studio: studio, editingName: $editingName).inspectorColumnWidth(280)
        }
        .navigationTitle("")
        .onChange(of: studio.status) { _, message in statusHint = message }
        .onChange(of: studio.sessionProblem, initial: true) { _, problem in if let problem { statusHint = problem } }
        .task(id: statusHint) {
            guard statusHint != nil else { return }
            do { try await Task.sleep(for: .seconds(4)); statusHint = nil }
            catch { } // A newer message restarts the timer.
        }
        .onOpenURL { url in
            studio.importImages([url])
        }
    }
    var sidebar: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                GroupTitle("Layers")
                Spacer()
                Text("\(studio.art.layers.count)").foregroundStyle(.secondary)
                Button { studio.importPanel() } label: { Image(systemName: "photo.badge.plus") }
                    .controlSize(.large)
                    .accessibilityLabel("Add Images").accessibilityIdentifier("add-images").keyboardShortcut("i").help("Add images as layers (⌘I)")
            }.padding(.horizontal, 16).padding(.vertical, 14)
            layers
            Divider()
            VStack(alignment: .leading, spacing: 12) {
                GroupTitle("Add a Pattern")
                LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 10) {
                    ForEach(Material.allCases.filter { $0 != .image }, id: \.self) { material in
                        Button {
                            studio.addPattern(material); studio.tab = .layer
                        } label: {
                            Label(material.label, systemImage: material.symbol)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }.accessibilityIdentifier("add-\(material.rawValue)")
                    }
                }.controlSize(.large)
            }.padding(16)
        }.buttonStyle(.bordered)
    }
    var layers: some View {
        VStack(spacing: 0) {
            List(selection: Binding(get: { studio.selected }, set: { studio.selected = $0; studio.tab = .layer })) {
                ForEach(Array(studio.art.layers.reversed())) { layer in
                    HStack(spacing: 9) {
                        thumbnail(layer).frame(width: 42, height: 46).clipped().cornerRadius(4)
                        VStack(alignment: .leading, spacing: 3) {
                            Text(layer.name).lineLimit(1)
                            Text(layer.blend.label + " · " + String(Int(layer.opacity * 100)) + "%")
                                .font(.caption).foregroundStyle(.secondary)
                        }
                        Spacer(minLength: 0)
                        Button {
                            studio.change("visible-\(layer.id)-\(UUID())") { a in
                                if let i = a.layers.firstIndex(where: { $0.id == layer.id }) { a.layers[i].visible.toggle() }
                            }
                        } label: {
                            Image(systemName: layer.visible ? "eye" : "eye.slash").foregroundStyle(.secondary)
                                .frame(width: 28, height: 28).contentShape(Rectangle())
                        }
                            .buttonStyle(.plain).help(layer.visible ? "Hide this layer" : "Show this layer")
                            .accessibilityLabel("Show \(layer.name)").accessibilityValue(layer.visible ? "on" : "off").accessibilityAddTraits(.isToggle)
                            .accessibilityIdentifier("layer-visible-\(layer.id.uuidString.prefix(8))")
                    }
                    .font(.system(size: 13)).padding(.vertical, 4)
                    .contentShape(Rectangle()).tag(layer.id)
                    .help(layer.sourcePath ?? "Drag to reorder " + layer.name)
                    .contextMenu {
                        Button("Duplicate Layer") { studio.selected = layer.id; studio.duplicate() }
                        Divider()
                        Button("Remove Layer") { studio.selected = layer.id; studio.remove() }
                    }
                }
                .onMove { offsets, destination in
                    studio.reorderLayers(fromOffsets: offsets, toOffset: destination)
                }
            }
            .listStyle(.sidebar).scrollContentBackground(.hidden)
            .frame(minHeight: 140, maxHeight: .infinity)

        }
    }
    func thumbnail(_ layer: Layer) -> some View {
        LayerThumbnail(layer: layer).equatable()
    }
    var canvas: some View {
        // Each preview opens at Fit; panels and inspector stay as arranged. Resetting the zoom
        // instead of recreating the canvas avoids relaying out the whole window and toolbar.
        ZoomCanvas(ratio: studio.art.ratio, tint: .meldAccent, fitWhenChanged: studio.activeTrialID, resolutionChanged: studio.setMagnifiedPreview) { size in
                let w = size.width
                let h = size.height
                ZStack {
                    if let preview = studio.preview {
                        Image(nsImage: preview).resizable().interpolation(.high).scaledToFit()
                    }
                    if studio.art.layers.isEmpty {
                        VStack(spacing: 14) {
                            Image(systemName: "photo.badge.plus").font(.system(size: 34, weight: .light))
                            Text("This preview has no layers.").font(.title2)
                            Button("Add Images…") { studio.importPanel() }.buttonStyle(.bordered)
                        }.foregroundStyle(Color(red: 0.22, green: 0.25, blue: 0.3))
                    }
                    if dropTarget { Rectangle().fill(Color.meldAccent.opacity(0.15)).overlay { RoundedRectangle(cornerRadius: 3).stroke(Color.meldAccent, lineWidth: 3) } }
                }.frame(width: w, height: h)
                    .background(.white).shadow(color: .black.opacity(0.10), radius: 8, y: 3)
                    .contentShape(Rectangle())
                    .gesture(DragGesture(minimumDistance: 0).onChanged { value in
                        guard studio.inspectorShown, studio.tab == .canvas else { return }
                        studio.moveWarpCentre(x: value.location.x / w, y: value.location.y / h)
                    })
        }
        .background(Color(nsColor: .windowBackgroundColor))
        .overlay(alignment: .top) {
            // Otherwise the colour controls, or all of them, would seem to do nothing.
            if let view = studio.canvasLabel {
                Text(view).font(.callout.weight(.medium)).padding(.horizontal, 10).padding(.vertical, 4)
                    .background(.regularMaterial, in: Capsule()).padding(.top, 20).allowsHitTesting(false)
            }
        }
        .overlay(alignment: .bottom) {
            if studio.materialsBusy || studio.rendering || studio.exporting || statusHint != nil {
                HStack(spacing: 6) {
                    if studio.materialsBusy || studio.rendering || studio.exporting { ProgressView().controlSize(.mini) }
                    Text(studio.importing ? "Adding images…" : studio.readingPhotos ? "Reading photos…" : studio.exporting ? "Exporting…" : studio.rendering ? "Updating…" : statusHint ?? "")
                }.font(.caption).lineLimit(2).padding(.horizontal, 10).padding(.vertical, 6)
                    .background(.regularMaterial, in: Capsule()).padding(8).padding(.bottom, 48).allowsHitTesting(false)
            }
        }
        .onDrop(of: [.fileURL], isTargeted: $dropTarget) { providers in
            // Files dropped together are opened together: several recipes make one row.
            let waiting = DispatchGroup(); var urls: [URL] = []
            for provider in providers {
                waiting.enter()
                provider.loadItem(forTypeIdentifier: "public.file-url", options: nil) { item, _ in
                    let url = (item as? Data).flatMap { URL(dataRepresentation: $0, relativeTo: nil) } ?? item as? URL
                    DispatchQueue.main.async { if let url { urls.append(url) }; waiting.leave() }
                }
            }
            waiting.notify(queue: .main) { studio.importImages(urls) }
            return true
        }
    }
}

/// The refinement toolbar, declared apart from the canvas and controls so adjustments don't
/// rebuild it: each item reads only what it shows. Panel recovery stays in the detail toolbar,
/// outside the collapsible inspector.
private struct RefinementToolbar: View, Equatable {
    let studio: Studio
    let editingName: Bool
    static func == (a: Self, b: Self) -> Bool { a.studio === b.studio && a.editingName == b.editingName }
    var body: some View {
        Color.clear.toolbar {
            if #available(macOS 26.0, *) {
                ToolbarItem(placement: .principal) { Title(studio: studio) }
                    .sharedBackgroundVisibility(.hidden)
            } else {
                ToolbarItem(placement: .principal) { Title(studio: studio) }
            }
            ToolbarItem(placement: .navigation) {
                Button { studio.showTrials() } label: { Label("Previews", systemImage: "square.grid.2x2") }
                    .keyboardShortcut(editingName ? nil : .cancelAction)
                    .help("Return to the previews (Esc). Adjustments stay with this one.").accessibilityIdentifier("previews")
            }
            if #available(macOS 26.0, *) { ToolbarSpacer(.fixed, placement: .navigation) }
            ToolbarItem(placement: .navigation) { Neighbours(studio: studio) }
            ToolbarItemGroup {
                UndoButton(studio: studio)
                RedoButton(studio: studio)
            }
            if #available(macOS 26.0, *) { ToolbarSpacer(.fixed) }
            ToolbarItemGroup {
                OriginalToggle(studio: studio)
                InspectorToggle(studio: studio)
            }
            if #available(macOS 26.0, *) { ToolbarSpacer(.fixed) }
            ToolbarItem { PickToggle(studio: studio) }
            if #available(macOS 26.0, *) { ToolbarSpacer(.fixed) }
            ToolbarItem { VariationsButton(studio: studio) }
            if #available(macOS 26.0, *) { ToolbarSpacer(.fixed) }
            ToolbarItem { ExportButton(studio: studio) }
        }
    }

    private struct Title: View {
        var studio: Studio
        var body: some View {
            Text(studio.activeTitle ?? "Meld").font(.subheadline).foregroundStyle(.secondary)
        }
    }
    private struct Neighbours: View {
        var studio: Studio
        var body: some View {
            ControlGroup {
                Button { studio.openAdjacentTrial(-1) } label: { Label("Previous Preview", systemImage: "chevron.left") }
                    .disabled(!studio.canOpenPrevious).help("Previous preview (⌘[)").accessibilityIdentifier("previous")
                Button { studio.openAdjacentTrial(1) } label: { Label("Next Preview", systemImage: "chevron.right") }
                    .disabled(!studio.canOpenNext).help("Next preview (⌘])").accessibilityIdentifier("next")
            }
        }
    }
    private struct UndoButton: View {
        var studio: Studio
        var body: some View {
            Button { studio.undo() } label: { Image(systemName: "arrow.uturn.backward") }
                .disabled(!studio.canUndo).accessibilityLabel("Undo").accessibilityIdentifier("undo").help("Undo (⌘Z)")
        }
    }
    private struct RedoButton: View {
        var studio: Studio
        var body: some View {
            Button { studio.redo() } label: { Image(systemName: "arrow.uturn.forward") }
                .disabled(!studio.canRedo).accessibilityLabel("Redo").accessibilityIdentifier("redo").help("Redo (⇧⌘Z)")
        }
    }
    private struct OriginalToggle: View {
        var studio: Studio
        var body: some View {
            Toggle(isOn: Binding(get: { studio.comparing }, set: { studio.showOriginal($0) })) {
                Image(systemName: "square.lefthalf.filled")
            }
            .toggleStyle(.button).accessibilityLabel("Show Original").accessibilityIdentifier("original")
            .help(studio.comparing ? "Show your adjustments" : "Show the original, without your adjustments")
        }
    }
    private struct InspectorToggle: View {
        @Bindable var studio: Studio
        var body: some View {
            Toggle(isOn: $studio.inspectorShown) { Image(systemName: "sidebar.right") }
                .toggleStyle(.button).accessibilityLabel("Inspector").accessibilityIdentifier("inspector")
                .help(studio.inspectorShown ? "Hide the inspector (⌥⌘I)" : "Show the inspector (⌥⌘I)")
        }
    }
    private struct PickToggle: View {
        var studio: Studio
        var body: some View {
            let picked = studio.activeTrialID.map { studio.favouriteTrials.contains($0) } == true
            Toggle(isOn: Binding(get: { picked }, set: { on in if let id = studio.activeTrialID { studio.setPick(id, on) } })) {
                Image(systemName: picked ? "star.fill" : "star")
            }
            .toggleStyle(.button).accessibilityLabel("Pick").accessibilityIdentifier("pick")
            .help(picked ? "Remove this preview from your picks (D)" : "Add this preview to your picks (F)")
        }
    }
    private struct ExportButton: View {
        var studio: Studio
        var body: some View {
            Button { studio.export() } label: {
                Image(systemName: "square.and.arrow.up").offset(y: -1)
            }
            .buttonStyle(.borderedProminent).buttonBorderShape(.circle).tint(.meldFill)
            .disabled(studio.exporting).accessibilityLabel("Export Picture…").accessibilityIdentifier("export").help("Export this picture (⌘E)")
        }
    }
}

/// In both toolbars, beside Export.
struct VariationsButton: View {
    var studio: Studio
    var body: some View {
        Menu { FocusButtons(studio: studio, id: studio.commandTarget, shortcuts: true) } label: {
            // The toolbar announces the image's own description, which is "burst" for this symbol,
            // whatever label the button has.
            Label { Text("Make 12 Variations") } icon: { Image(nsImage: NSImage(systemSymbolName: "square.stack.3d.down.right", accessibilityDescription: "Make 12 Variations")!) }
        } primaryAction: { if let id = studio.commandTarget { studio.makeVariations(of: id) } }
        .disabled(!studio.canMakeVariations).accessibilityIdentifier("variations")
        .help("Make 12 variations of this preview, with its adjustments (V). The arrow varies only composition, colour or pattern.")
    }
}

// Geometry, opacity and selection changes do not rebuild sidebar image thumbnails.
private struct LayerThumbnail: View, Equatable {
    let layer: Layer
    static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.layer.image == rhs.layer.image && lhs.layer.material == rhs.layer.material &&
        lhs.layer.frequency == rhs.layer.frequency && lhs.layer.ink == rhs.layer.ink && lhs.layer.paper == rhs.layer.paper
    }
    var body: some View {
        if let image = layer.image?.thumbnail {
            Image(decorative: image, scale: 1).resizable().scaledToFill()
        } else if let image = Renderer.pattern(layer, w: 80, h: 80) {
            Image(decorative: image, scale: 1).resizable().scaledToFill()
        } else { Rectangle().fill(layer.ink.color) }
    }
}
