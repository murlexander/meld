import SwiftUI
import AppKit

private typealias TrialState<Value> = SwiftUI.State<Value>

/// What Meld shows while there are no previews.
struct StartView: View {
    @Bindable var studio: Studio
    @TrialState private var dropTarget = false
    var body: some View {
        VStack(spacing: 22) {
            Image(systemName: "folder").font(.system(size: 44, weight: .light)).foregroundStyle(.secondary).accessibilityHidden(true)
            VStack(spacing: 6) {
                Text("Choose a folder of photos").font(.title2.weight(.medium)).accessibilityAddTraits(.isHeader)
                Text("Meld makes 36 abstract previews from it. RAW files and subfolders are included.").foregroundStyle(.secondary)
            }.multilineTextAlignment(.center)
            VStack(spacing: 16) {
                if let folder = studio.sourceFolder {
                    folderButton(folder.lastPathComponent).buttonStyle(.bordered).help("Choose another folder (⌘O)\n\(folder.path)")
                    HStack {
                        Text("Format").accessibilityHidden(true)
                        Spacer()
                        Picker("Format", selection: $studio.batchAspect) {
                            ForEach(Artwork.aspects, id: \.self) { Text($0).tag($0) }
                        }.pickerStyle(.segmented).labelsHidden().fixedSize().tint(.meldFill).accessibilityIdentifier("format")
                    }
                    Button { studio.makeTrials() } label: { Text("Make 36 Previews").frame(maxWidth: .infinity) }
                        .buttonStyle(.borderedProminent).tint(.meldFill).keyboardShortcut(.defaultAction)
                        .disabled(!studio.canMakeTrials).accessibilityIdentifier("make")
                } else {
                    folderButton("Choose Folder…").buttonStyle(.borderedProminent).tint(.meldFill).help("Choose a folder of photos (⌘O)")
                }
                if studio.canBringBack {
                    Button("Bring Back Previous Session") { studio.bringBackSession() }.buttonStyle(.bordered).accessibilityIdentifier("bring-back")
                }
            }.controlSize(.large).frame(width: 360)
        }.padding(24).frame(maxWidth: .infinity, maxHeight: .infinity)
            .safeAreaInset(edge: .bottom) { MessageBar(studio: studio).padding(.bottom, 16) }
            .background(Color(nsColor: .windowBackgroundColor))
            .overlay { if dropTarget { RoundedRectangle(cornerRadius: 10).strokeBorder(Color.meldAccent, lineWidth: 3).padding(8) } }
            .dropDestination(for: URL.self) { urls, _ in studio.dropFolder(urls) } isTargeted: { dropTarget = $0 }
            .navigationTitle("Meld")
    }
    private func folderButton(_ title: String) -> some View {
        Button { studio.chooseSourceFolder() } label: {
            Label(title, systemImage: "folder").lineLimit(1).truncationMode(.middle).frame(maxWidth: .infinity)
        }.accessibilityLabel("Choose Folder…").accessibilityValue(studio.sourceFolder?.lastPathComponent ?? "").accessibilityIdentifier("folder")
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
            .safeAreaInset(edge: .bottom, spacing: 0) { MessageBar(studio: studio).padding(.bottom, studio.hasMessage ? 16 : 0) }
            .task {
                // Wait for the first layout so the selected row exists before scrolling.
                try? await Task.sleep(for: .milliseconds(30))
                if let id = studio.gridSelection { proxy.scrollTo(id, anchor: .center) }
                // The start screen's button still has the focus when the grid appears.
                gridFocused = true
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
        .background(Color(nsColor: .windowBackgroundColor)).navigationTitle("Previews")
        .background { TrialsToolbar(studio: studio).equatable() }
    }

    private var emptyState: some View {
        VStack(spacing: 14) {
            if studio.makingTrials { ProgressView(); Text(studio.trialMessage) }
            else {
                Text("You have no picks yet. The star below a preview adds it.")
                Button("Show All Previews") { studio.picksOnly = false }.buttonStyle(.bordered).accessibilityIdentifier("show-all")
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
                                Text(group.title).font(.headline).accessibilityAddTraits(.isHeader).accessibilityIdentifier("set-\(group.id)")
                                Text("\(items.count)").foregroundStyle(.secondary).monospacedDigit().accessibilityLabel(counted(items.count, "preview"))
                            }
                        }
                        LazyVGrid(columns: [GridItem(.adaptive(minimum: cellWidth), spacing: spacing)], spacing: 16) {
                            ForEach(items) { trial in
                                TrialCell(studio: studio, trial: trial, adjusted: trial.adjusted, selected: studio.gridSelection == trial.id, focused: gridFocused && studio.gridSelection == trial.id,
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
    /// Whether the arrow keys move this selection.
    let focused: Bool
    let picked: Bool
    let width: CGFloat
    let busy: Bool
    let varyDisabled: Bool
    let copying: Bool
    let problem: String?
    let focus: () -> Void
    static func == (a: Self, b: Self) -> Bool {
        a.studio === b.studio && a.trial.id == b.trial.id && a.trial.thumbnail === b.trial.thumbnail && a.trial.title == b.trial.title
            && a.adjusted == b.adjusted && a.selected == b.selected && a.focused == b.focused && a.picked == b.picked && a.width == b.width
            && a.busy == b.busy && a.varyDisabled == b.varyDisabled && a.copying == b.copying && a.problem == b.problem
    }
    var body: some View {
        let pickCommand = picked ? "Remove from Picks" : "Add to Picks", outline = focused ? Color.meldAccent : .secondary
        VStack(spacing: 4) {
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
                .accessibilityElement().accessibilityLabel("Preview \(trial.title)").accessibilityIdentifier("preview-\(trial.number)")
                .accessibilityValue([picked ? "picked" : nil, adjusted ? "adjusted" : nil, problem].compactMap { $0 }.joined(separator: ", "))
                .accessibilityAddTraits(selected ? [.isSelected, .isButton] : .isButton)
                .accessibilityAction { studio.openTrial(trial.id) }
                .accessibilityAction(named: "Refine") { studio.openTrial(trial.id) }
                .accessibilityAction(named: pickCommand) { studio.toggleFavourite(trial.id) }
                .accessibilityAction(named: "Make 12 Variations") { studio.makeVariations(of: trial.id) }
            HStack(spacing: 5) {
                Text(trial.title).font(.caption).foregroundStyle(selected ? .primary : .secondary).accessibilityHidden(true)
                if adjusted { Image(systemName: "slider.horizontal.3").font(.caption2).foregroundStyle(.secondary).help("Adjusted").accessibilityHidden(true) }
                Spacer(minLength: 0)
                Button { studio.toggleFavourite(trial.id) } label: {
                    Image(systemName: picked ? "star.fill" : "star")
                        .foregroundStyle(picked ? Color.meldAccent : .secondary)
                        .frame(width: 28, height: 28).contentShape(Rectangle())
                }.buttonStyle(.plain).help("\(pickCommand) (\(picked ? "D" : "F"))")
                    .accessibilityRepresentation { Toggle("Pick \(trial.title)", isOn: Binding(get: { picked }, set: { _ in studio.toggleFavourite(trial.id) })) }
                    .accessibilityIdentifier("pick-\(trial.number)")
            }.padding(.leading, 2)
        }
        .padding(6)
        .background(selected ? outline.opacity(0.16) : .clear, in: RoundedRectangle(cornerRadius: 8))
        .overlay { if selected { RoundedRectangle(cornerRadius: 8).strokeBorder(outline, lineWidth: 2) } }
        .contextMenu {
            Button("Refine") { studio.openTrial(trial.id) }.disabled(busy)
            Button(pickCommand) { studio.toggleFavourite(trial.id) }
            Button("Make 12 Variations") { studio.makeVariations(of: trial.id) }.disabled(varyDisabled)
            Menu("Vary Only") { FocusButtons(studio: studio, id: trial.id) }.disabled(varyDisabled)
            Divider()
            Button("Copy Image") { studio.copyImage(of: trial.id) }.disabled(copying)
        }
    }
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
            ToolbarItem(placement: .navigation) { FolderButton(studio: studio) }
            if #available(macOS 26.0, *) { ToolbarSpacer(.fixed, placement: .navigation) }
            ToolbarItem(placement: .navigation) { FilterPicker(studio: studio) }
            if #available(macOS 26.0, *) {
                ToolbarItem(placement: .principal) { StatusLine(studio: studio) }
                    .sharedBackgroundVisibility(.hidden)
            } else {
                ToolbarItem(placement: .principal) { StatusLine(studio: studio) }
            }
            ToolbarItem { MakeButton(studio: studio) }
            if #available(macOS 26.0, *) { ToolbarSpacer(.fixed) }
            ToolbarItem { VariationsButton(studio: studio) }
            ToolbarItem { LiveButton(studio: studio) }
            if #available(macOS 26.0, *) { ToolbarSpacer(.fixed) }
            ToolbarItem { ExportPicksButton(studio: studio) }
        }
    }

    private struct FolderButton: View {
        var studio: Studio
        var body: some View {
            Button { studio.chooseSourceFolder() } label: {
                Label(studio.sourceFolder?.lastPathComponent ?? "Folder", systemImage: "folder")
                    .labelStyle(.titleAndIcon).lineLimit(1).truncationMode(.middle).frame(maxWidth: 220)
            }
            .accessibilityLabel("Choose Folder…").accessibilityValue(studio.sourceFolder?.lastPathComponent ?? "none").accessibilityIdentifier("folder")
            .help("Choose the folder for the next set (⌘O)\n\(studio.sourceFolder?.path ?? "No folder chosen")")
        }
    }
    private struct FilterPicker: View {
        @Bindable var studio: Studio
        var body: some View {
            Picker("Show", selection: $studio.picksOnly) {
                Text("All").tag(false)
                Text("Picks").tag(true)
            }
            .pickerStyle(.segmented).tint(.meldFill).accessibilityIdentifier("filter")
            .help("Show all previews or only your picks")
        }
    }
    private struct MakeButton: View {
        @Bindable var studio: Studio
        var body: some View {
            if studio.makingTrials {
                Button { studio.stop() } label: { Image(systemName: "stop.fill") }
                    .accessibilityLabel("Stop").accessibilityIdentifier("stop").help("Stop and keep the finished previews (⌘.)")
            } else {
                Menu {
                    Picker("Format", selection: $studio.batchAspect) {
                        ForEach(Artwork.aspects, id: \.self) { Text($0).tag($0) }
                    }.pickerStyle(.inline)
                } label: {
                    Label { Text("Make 36 Previews") } icon: { Image(nsImage: NSImage(systemSymbolName: "arrow.clockwise", accessibilityDescription: "Make 36 Previews")!) }
                } primaryAction: { studio.makeTrials() }
                .disabled(!studio.canMakeTrials).accessibilityIdentifier("make")
                .help("Make 36 previews from the folder (⌘R). Picks and adjusted previews stay. The arrow sets the format.")
            }
        }
    }
    private struct LiveButton: View {
        var studio: Studio
        var body: some View {
            Button { studio.playLive() } label: {
                Label { Text("Play Live") } icon: { Image(nsImage: NSImage(systemSymbolName: "play", accessibilityDescription: "Play Live")!) }
            }
            .disabled(!studio.canPlayLive).accessibilityIdentifier("live")
            .help("Play your picks, or the folder if there are none, as one moving picture that fills the screen (⌘L)")
        }
    }
    private struct ExportPicksButton: View {
        var studio: Studio
        var body: some View {
            if studio.exportingTrials {
                Button { studio.stop() } label: { Image(systemName: "stop.fill") }
                    .accessibilityLabel("Stop").accessibilityIdentifier("stop").help("Stop and keep the finished pictures (⌘.)")
            } else {
                Button { studio.exportTrials() } label: {
                    Image(systemName: "square.and.arrow.up").offset(y: -1)
                }
                .buttonStyle(.borderedProminent).buttonBorderShape(.circle).tint(.meldFill)
                .disabled(!studio.canExportPicks).accessibilityLabel("Export Picks…").accessibilityIdentifier("export")
                .help("Export \(counted(studio.favouriteTrials.count, "pick")) as pictures with a contact sheet (⌘E)")
            }
        }
    }
}
