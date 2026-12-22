import SwiftUI
import AppKit

private typealias TrialState<Value> = SwiftUI.State<Value>

struct MaterialView: View {
    @Bindable var studio: Studio
    var body: some View {
        VStack(spacing: 22) {
            Spacer()
            Image(systemName: "folder").font(.system(size: 44, weight: .light)).foregroundStyle(.secondary)
            Text("Start with your material").font(.title2.weight(.medium))
            Text("Meld will turn your images into 36 possibilities.").foregroundStyle(.secondary)
            VStack(spacing: 16) {
                Button { studio.chooseSourceFolder() } label: {
                    Label(studio.sourceFolder?.lastPathComponent ?? "Choose source folder…", systemImage: "folder")
                        .lineLimit(1).truncationMode(.middle).frame(maxWidth: .infinity, minHeight: 24)
                }.modifier(StudioButtons()).controlSize(.large)
                    .help(studio.sourceFolder?.path ?? "Choose photos, textures, or RAW files")
                if studio.sourceFolder != nil {
                    Picker("Format", selection: $studio.batchAspect) {
                        Text("Square").tag("Square"); Text("Portrait").tag("Portrait"); Text("Landscape").tag("Landscape")
                    }.pickerStyle(.segmented).labelsHidden()
                    Button { studio.makeTrials() } label: {
                        Label("Generate 36 previews", systemImage: "sparkles").frame(maxWidth: .infinity, minHeight: 28)
                    }.modifier(StudioButtons(prominent: true)).controlSize(.large)
                        .disabled(studio.materialsBusy || studio.makingTrials || studio.exportingTrials).keyboardShortcut(.defaultAction)
                }
                Text("Photos, textures and RAW. Subfolders included.")
                    .font(.caption).foregroundStyle(.secondary)
            }.frame(width: 360)
            if studio.sourceScanning { ProgressView().controlSize(.small) }
            if let problem = studio.sessionProblem { Label(problem, systemImage: "exclamationmark.triangle").foregroundStyle(.secondary) }
            if !studio.trials.isEmpty {
                Button("Back to previews") { studio.showTrials() }.buttonStyle(.plain).foregroundStyle(.secondary)
            } else if studio.canBringBack {
                Button("Bring back previous session") { studio.bringBackSession() }.buttonStyle(.plain).foregroundStyle(.secondary)
            }
            Spacer()
        }.frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Color(nsColor: .windowBackgroundColor)).navigationTitle("Meld")
    }
}

struct TrialsView: View {
    var studio: Studio
    @TrialState private var columns = 4
    @FocusState private var gridFocused: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    private static let top = "top"
    private var cellWidth: CGFloat { studio.thumbnailSize }
    private let spacing: CGFloat = 18, margin: CGFloat = 24
    var body: some View {
        VStack(spacing: 0) {
            Group {
                ScrollViewReader { proxy in
                    ScrollView {
                        if studio.visibleTrials.isEmpty { emptyState } else {
                            // Measure inside the scroll view so a visible scroller is excluded.
                            grid.id(Self.top).background { GeometryReader { content in
                                Color.clear
                                    .onAppear { columns = columnCount(content.size.width) }
                                    .onChange(of: content.size.width) { _, width in columns = columnCount(width) }
                                    .onChange(of: studio.thumbnailSize) { _, _ in columns = columnCount(content.size.width) }
                            }}
                        }
                    }
                    .onChange(of: studio.gridSelection) { _, id in
                        guard let id else { return }
                        // The first preview brings the heading of its row into view. New rows start there.
                        let first = id == studio.visibleTrials.first?.id
                        withAnimation(reduceMotion ? nil : .easeOut(duration: 0.15)) {
                            if first { proxy.scrollTo(Self.top, anchor: .top) } else { proxy.scrollTo(id) }
                        }
                    }
                    .task {
                        // Wait for the first layout so the selected row exists before scrolling.
                        try? await Task.sleep(for: .milliseconds(30))
                        if let id = studio.gridSelection { proxy.scrollTo(id, anchor: .center) }
                    }
                }
            }
            .focusable().focused($gridFocused).focusEffectDisabled()
            .onKeyPress(keys: [.leftArrow, .rightArrow, .upArrow, .downArrow, .return, .space]) { press in
                switch press.key {
                case .leftArrow: studio.moveSelection(by: -1)
                case .rightArrow: studio.moveSelection(by: 1)
                case .upArrow: studio.moveSelectionVertically(-1, columns: columns)
                case .downArrow: studio.moveSelectionVertically(1, columns: columns)
                default: if let id = studio.gridSelection { studio.openTrial(id) }
                }
                return .handled
            }
            // Louppe's culling keys: F picks, D removes the pick.
            // Russian-layout letters on the same keys (а, в, м) work too; Caps Lock is ignored.
            .onKeyPress(characters: CharacterSet(charactersIn: "fdvFDVавмАВМ=")) { press in
                if press.characters == "=" {
                    guard press.modifiers.subtracting(.capsLock) == .command else { return .ignored }
                    studio.zoomThumbnails(1); return .handled // ⌘= without Shift, as in Photos
                }
                guard press.modifiers.subtracting([.shift, .capsLock]).isEmpty, let id = studio.gridSelection else { return .ignored }
                switch press.characters.lowercased() {
                case "f", "а": studio.setPick(id, true)
                case "d", "в": studio.setPick(id, false)
                default: if studio.canMakeVariations { studio.makeVariations(of: id) }
                }
                return .handled
            }
            .onAppear { gridFocused = true }
            Divider()
            HStack {
                if let problem = studio.sessionProblem {
                    Label("\(problem) Export your picks before closing.", systemImage: "exclamationmark.triangle").help(problem)
                } else { Text("New sets keep your picks. Meld reopens with this session.") }
                Spacer()
                Text("Double-click to refine · F to pick, D to unpick · V for variations · ⌘+ ⌘− to resize")
            }.font(.caption).foregroundStyle(.secondary).padding(10)
        }.background(Color(nsColor: .windowBackgroundColor)).navigationTitle("")
            .background { TrialsToolbar(studio: studio).equatable() }
    }

    private var emptyState: some View {
        VStack(spacing: 14) {
            if studio.makingTrials { ProgressView(); Text(studio.trialMessage) }
            else if studio.picksOnly {
                Text("Star a preview to add it to your picks.")
                Button("Show all previews") { studio.picksOnly = false }.buttonStyle(.bordered)
            } else {
                Text("No previews yet.")
                Button("Choose material") { studio.chooseMaterial() }.buttonStyle(.bordered)
            }
        }.foregroundStyle(.secondary).frame(maxWidth: .infinity).padding(.top, 120)
    }

    private var grid: some View {
        // One pass over the visible previews per update, rather than filtering them per row.
        let visible = Dictionary(grouping: studio.visibleTrials, by: \.group)
        let busy = studio.makingTrials, varyDisabled = studio.materialsBusy || studio.makingTrials || studio.exportingTrials
        return VStack(alignment: .leading, spacing: 26) {
            ForEach(studio.groups) { group in
                if let items = visible[group.id] {
                    VStack(alignment: .leading, spacing: 12) {
                        if studio.groups.count > 1 {
                            HStack(alignment: .firstTextBaseline, spacing: 8) {
                                Text(group.title).font(.headline)
                                Text("\(items.count)").foregroundStyle(.secondary).monospacedDigit()
                            }
                        }
                        LazyVGrid(columns: [GridItem(.adaptive(minimum: cellWidth), spacing: spacing)], spacing: 16) {
                            ForEach(items) { trial in
                                TrialCell(studio: studio, trial: trial, adjusted: trial.adjusted, selected: studio.gridSelection == trial.id,
                                          picked: studio.favouriteTrials.contains(trial.id), width: cellWidth, busy: busy,
                                          varyDisabled: varyDisabled, copying: studio.copying, problem: studio.problem(with: trial), focus: { gridFocused = true })
                                    .equatable().id(trial.id)
                            }
                        }
                    }
                }
            }
        }.padding(margin)
    }

    private func columnCount(_ width: CGFloat) -> Int {
        max(1, Int((width - margin * 2 + spacing) / (cellWidth + spacing)))
    }
}

/// One grid preview. It compares only what it shows, so a pick or selection change
/// re-renders the cells it touches instead of every preview in the grid.
private struct TrialCell: View, Equatable {
    let studio: Studio
    let trial: Trial
    let adjusted: Bool
    let selected: Bool
    let picked: Bool
    let width: CGFloat
    let busy: Bool
    let varyDisabled: Bool
    let copying: Bool
    let problem: String?
    let focus: () -> Void
    static func == (a: Self, b: Self) -> Bool {
        a.studio === b.studio && a.trial.id == b.trial.id && a.trial.thumbnail === b.trial.thumbnail && a.trial.title == b.trial.title
            && a.adjusted == b.adjusted && a.selected == b.selected && a.picked == b.picked && a.width == b.width
            && a.busy == b.busy && a.varyDisabled == b.varyDisabled && a.copying == b.copying && a.problem == b.problem
    }
    var body: some View {
        VStack(spacing: 8) {
            Image(decorative: trial.thumbnail, scale: 1).resizable().scaledToFit()
                .frame(maxWidth: .infinity).frame(height: width - 12)
                .background(Color(nsColor: .controlBackgroundColor))
                .overlay(alignment: .topTrailing) {
                    if problem != nil {
                        Image(systemName: "exclamationmark.triangle.fill").symbolRenderingMode(.multicolor).padding(5)
                            .background(.regularMaterial, in: Circle()).padding(6)
                    }
                }
                .contentShape(Rectangle())
                .help(problem ?? "")
                .onTapGesture(count: 2) { guard !studio.makingTrials else { return }; studio.openTrial(trial.id) }
                .simultaneousGesture(TapGesture().onEnded { studio.gridSelection = trial.id; focus() })
                .onDrag { studio.dragProvider(for: trial.id) }
                .accessibilityLabel("Preview \(trial.title)").accessibilityValue(problem ?? "").accessibilityAddTraits(selected ? [.isSelected, .isButton] : .isButton)
                .accessibilityAction { studio.openTrial(trial.id) }
            HStack(spacing: 5) {
                Text(trial.title).font(.caption).foregroundStyle(selected ? .primary : .secondary)
                if adjusted { Image(systemName: "slider.horizontal.3").font(.caption2).foregroundStyle(.secondary).help("Adjusted") }
                Spacer(minLength: 0)
                Button { studio.toggleFavourite(trial.id) } label: {
                    Image(systemName: picked ? "star.fill" : "star")
                        .foregroundStyle(picked ? Color.accentColor : .secondary)
                }.buttonStyle(.plain).padding(3)
                    .accessibilityLabel("\(picked ? "Unpick" : "Pick") preview \(trial.number)")
            }.padding(.horizontal, 2)
        }
        .padding(6)
        .background(selected ? Color.accentColor.opacity(0.16) : .clear, in: RoundedRectangle(cornerRadius: 8))
        .overlay { if selected { RoundedRectangle(cornerRadius: 8).strokeBorder(Color.accentColor, lineWidth: 2) } }
        .contextMenu {
            Button("Refine") { studio.openTrial(trial.id) }.disabled(busy)
            Button(picked ? "Remove from picks" : "Add to picks") { studio.toggleFavourite(trial.id) }
            Button("Make 12 variations") { studio.makeVariations(of: trial.id) }.disabled(varyDisabled)
            Menu("Vary only") { FocusButtons(studio: studio, id: trial.id) }.disabled(varyDisabled)
            Divider()
            Button("Copy image") { studio.copyImage(of: trial.id) }.disabled(copying)
        }
    }
}

/// Menu items for a row of variations that changes one thing. The arrow menus add a header and the
/// File menu's shortcuts; a preview's own menu can't, because the shortcuts act on the selection.
struct FocusButtons: View {
    let studio: Studio
    let id: UUID?
    var shortcuts = false
    var body: some View {
        if shortcuts { Section("Vary Only") { items } } else { items }
    }
    private var items: some View {
        ForEach(Array(VariationFocus.single.enumerated()), id: \.element) { index, focus in
            Button(focus.rawValue.capitalized) { if let id { studio.makeVariations(of: id, focus: focus) } }
                .keyboardShortcut(shortcuts ? KeyboardShortcut(VariationFocus.shortcut(index), modifiers: [.command, .option]) : nil)
        }
    }
}
extension VariationFocus {
    static func shortcut(_ index: Int) -> KeyEquivalent { KeyEquivalent(Character("\(index + 1)")) }
}

/// The window toolbar owns navigation and actions, as in Louppe. It is declared apart from
/// the grid and never re-evaluated: each item observes the model itself. Rebuilding the whole
/// toolbar on every change (each preview arriving, each pick) cost about as much main-thread
/// time as the grid.
private struct TrialsToolbar: View, Equatable {
    let studio: Studio
    static func == (a: Self, b: Self) -> Bool { a.studio === b.studio }
    var body: some View {
        Color.clear.toolbar {
            ToolbarItemGroup(placement: .navigation) { SourceButton(studio: studio) }
            if #available(macOS 26.0, *) {
                ToolbarItem(placement: .principal) { TrialsStatus(studio: studio) }
                    .sharedBackgroundVisibility(.hidden)
            } else {
                ToolbarItem(placement: .principal) { TrialsStatus(studio: studio) }
            }
            ToolbarItemGroup {
                PicksToggle(studio: studio)
                VariationsButton(studio: studio)
            }
            if #available(macOS 26.0, *) { ToolbarSpacer(.fixed) }
            ToolbarItem { GenerateButton(studio: studio) }
            if #available(macOS 26.0, *) { ToolbarSpacer(.fixed) }
            ToolbarItem { ExportPicksButton(studio: studio) }
        }
    }

    private struct SourceButton: View {
        var studio: Studio
        var body: some View {
            Button { studio.chooseMaterial() } label: {
                Label(studio.trialsFolder?.lastPathComponent ?? studio.sourceFolder?.lastPathComponent ?? "Source folder", systemImage: "folder")
                    .labelStyle(.titleAndIcon).lineLimit(1).truncationMode(.middle).frame(maxWidth: 220)
            }
            .accessibilityLabel("Choose material")
            .help("Choose material for the next set · \(studio.trialsFolder?.path ?? studio.sourceFolder?.path ?? "No source folder")")
        }
    }
    private struct TrialsStatus: View {
        var studio: Studio
        var body: some View {
            VStack(spacing: 2) {
                Text("\(counted(studio.visibleTrials.count, "preview")) · \(counted(studio.favouriteTrials.count, "pick"))")
                    .monospacedDigit()
                HStack(spacing: 6) {
                    if studio.makingTrials || studio.exportingTrials || studio.readingPhotos { ProgressView().controlSize(.mini) }
                    Text(studio.readingPhotos ? "Reading photos…" : studio.exportingTrials
                         ? "Exporting \(studio.trialExportProgress) of \(studio.trialExportTotal)…"
                         : studio.trialMessage)
                }
            }.font(.caption).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
                .frame(maxWidth: 320).help(studio.trialMessage)
        }
    }
    private struct PicksToggle: View {
        @Bindable var studio: Studio
        var body: some View {
            Toggle(isOn: $studio.picksOnly) {
                Image(systemName: studio.picksOnly ? "star.fill" : "star")
            }
            .toggleStyle(.button).accessibilityLabel("Show picks only")
            .accessibilityValue(counted(studio.favouriteTrials.count, "pick"))
            .help(studio.picksOnly ? "Show all previews" : "Show \(counted(studio.favouriteTrials.count, "picked preview"))")
        }
    }
    private struct VariationsButton: View {
        var studio: Studio
        var body: some View {
            Menu { FocusButtons(studio: studio, id: studio.gridSelection, shortcuts: true) } label: {
                // The toolbar announces the image's own description, which is "burst" for this symbol,
                // whatever label the button has.
                Label { Text("Variations") } icon: { Image(nsImage: NSImage(systemSymbolName: "square.stack.3d.down.right", accessibilityDescription: "Variations")!) }
            } primaryAction: { if let id = studio.gridSelection { studio.makeVariations(of: id) } }
            .disabled(!studio.canMakeVariations)
            .help("Make 12 variations of the selected preview (V). The arrow varies only composition, colour or pattern.")
        }
    }
    private struct GenerateButton: View {
        var studio: Studio
        var body: some View {
            if studio.makingTrials {
                Button { studio.cancelTrials() } label: { Image(systemName: "stop.fill") }
                    .accessibilityLabel("Stop generation").help("Stop and keep completed previews")
            } else {
                Button { studio.makeTrials() } label: { Image(systemName: "sparkles") }
                    .disabled(studio.sourceFolder == nil || studio.materialsBusy || studio.exportingTrials)
                    .accessibilityLabel("New 36 previews")
                    .help("Make a new set from the source folder; your picks stay (⌘R)")
            }
        }
    }
    private struct ExportPicksButton: View {
        var studio: Studio
        var body: some View {
            if studio.exportingTrials {
                Button { studio.cancelTrialExport() } label: { Image(systemName: "stop.fill") }
                    .accessibilityLabel("Stop export").help("Stop and keep completed exports")
            } else {
                Button { studio.exportTrials() } label: {
                    Image(systemName: "square.and.arrow.up").offset(y: -1)
                }
                .buttonStyle(.borderedProminent).buttonBorderShape(.circle)
                .disabled(studio.favouriteTrials.isEmpty || studio.makingTrials || studio.materialsBusy)
                .accessibilityLabel("Export picks").help("Export \(counted(studio.favouriteTrials.count, "pick")) as PNGs and a contact sheet")
            }
        }
    }
}
