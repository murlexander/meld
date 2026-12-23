import SwiftUI
import AppKit

/// The menu bar. Each menu's items are a view of their own, so an edit or a new preview updates
/// the menu that shows it and never the window.
struct MeldCommands: Commands {
    let studio: Studio
    var body: some Commands {
        CommandGroup(replacing: .newItem) { FileItems(studio: studio) }
        CommandGroup(replacing: .saveItem) { ExportItems(studio: studio) }
        CommandGroup(replacing: .undoRedo) { UndoItems(studio: studio) }
        CommandGroup(after: .pasteboard) { CopyItem(studio: studio) }
        CommandGroup(before: .toolbar) { ViewItems(studio: studio) }
        SidebarCommands()
        CommandMenu("Preview") { PreviewItems(studio: studio) }
    }
}

private struct FileItems: View {
    let studio: Studio
    var body: some View {
        Button("Choose Folder…") { studio.chooseSourceFolder() }.keyboardShortcut("o")
        Button("Open Recipe…") { studio.openRecipePanel() }.keyboardShortcut("o", modifiers: [.command, .shift]).disabled(!studio.canOpenRecipes)
        Divider()
        Button("Make 36 Previews") { studio.makeTrials() }.keyboardShortcut("r").disabled(!studio.canMakeTrials)
        Button("Stop") { studio.stop() }.keyboardShortcut(".").disabled(!studio.canStop)
        Divider()
    }
}
private struct ExportItems: View {
    let studio: Studio
    var body: some View {
        // One item for what the screen's own Export button does.
        let refining = studio.stage == .refine
        Button(refining ? "Export Picture…" : "Export Picks…") { if refining { studio.export() } else { studio.exportTrials() } }
            .keyboardShortcut("e").disabled(refining ? studio.exporting : !studio.canExportPicks)
        Divider()
        Button("Start Fresh") { studio.startFresh() }.disabled(!studio.canStartFresh)
        Button("Bring Back Previous Session") { studio.bringBackSession() }.disabled(!studio.canBringBack)
    }
}
private struct UndoItems: View {
    let studio: Studio
    var body: some View {
        let refining = studio.stage == .refine
        Button("Undo") { studio.undo() }.keyboardShortcut("z").disabled(!refining || !studio.canUndo)
        Button("Redo") { studio.redo() }.keyboardShortcut("z", modifiers: [.command, .shift]).disabled(!refining || !studio.canRedo)
    }
}
private struct CopyItem: View {
    let studio: Studio
    var body: some View {
        Divider()
        Button("Copy Image") { studio.copyImage() }.keyboardShortcut("c", modifiers: [.command, .shift])
            .disabled(studio.commandTarget == nil || studio.copying)
    }
}
private struct ViewItems: View {
    let studio: Studio
    var body: some View {
        let refining = studio.stage == .refine
        Group {
            Toggle("All", isOn: Binding(get: { !studio.picksOnly }, set: { _ in studio.picksOnly = false }))
            Toggle("Picks", isOn: Binding(get: { studio.picksOnly }, set: { _ in studio.picksOnly = true }))
        }.disabled(studio.stage != .previews)
        Divider()
        Button("Play Live") { studio.playLive() }.keyboardShortcut("l").disabled(!studio.canPlayLive)
        Divider()
        Button("Zoom In") { studio.zoom(1) }.keyboardShortcut("+").disabled(!studio.canZoom(1))
        Button("Zoom Out") { studio.zoom(-1) }.keyboardShortcut("-").disabled(!studio.canZoom(-1))
        Button("Zoom to Fit") { studio.zoom(0) }.keyboardShortcut("0").disabled(!refining)
        // An inline picker brings its own separators.
        Picker("Picture", selection: Binding(get: { studio.study }, set: { studio.setStudy($0) })) {
            ForEach(Array(Study.allCases.enumerated()), id: \.element) { index, study in
                Text(study.rawValue).tag(study).keyboardShortcut(KeyEquivalent(Character("\(index + 1)")), modifiers: .command)
            }
        }.pickerStyle(.inline).disabled(!refining)
        Button(studio.inspectorShown ? "Hide Inspector" : "Show Inspector") { studio.inspectorShown.toggle() }
            .keyboardShortcut("i", modifiers: [.command, .option]).disabled(!refining)
    }
}
private struct PreviewItems: View {
    let studio: Studio
    var body: some View {
        let refining = studio.stage == .refine, target = studio.commandTarget
        Button("Refine") { if let target { studio.openTrial(target) } }.disabled(refining || target == nil || studio.makingTrials)
        Button(target.map { studio.favouriteTrials.contains($0) } == true ? "Remove from Picks" : "Add to Picks") {
            if let target { studio.toggleFavourite(target) }
        }.disabled(target == nil)
        Divider()
        Button("Make 12 Variations") { if let target { studio.makeVariations(of: target) } }
            .keyboardShortcut("r", modifiers: [.command, .option]).disabled(!studio.canMakeVariations)
        Menu("Vary Only") { FocusButtons(studio: studio, id: target, shortcuts: true) }.disabled(!studio.canMakeVariations)
        Divider()
        Button("Previous Preview") { studio.openAdjacentTrial(-1) }.keyboardShortcut("[").disabled(!refining || !studio.canOpenPrevious)
        Button("Next Preview") { studio.openAdjacentTrial(1) }.keyboardShortcut("]").disabled(!refining || !studio.canOpenNext)
        Divider()
        Toggle("Show Original", isOn: Binding(get: { studio.comparing }, set: { studio.showOriginal($0) })).disabled(!refining)
        Button("Reset to Original") { studio.resetActiveTrial() }.disabled(!refining || !studio.canReset)
    }
}

/// Menu items for a row of variations that changes one thing. A preview's own menu shows no
/// shortcuts, because those act on the selection.
struct FocusButtons: View {
    let studio: Studio
    let id: UUID?
    var shortcuts = false
    var body: some View {
        ForEach(Array(VariationFocus.single.enumerated()), id: \.element) { index, focus in
            Button(focus.rawValue.capitalized) { if let id { studio.makeVariations(of: id, focus: focus) } }
                .keyboardShortcut(shortcuts ? KeyboardShortcut(KeyEquivalent(Character("\(index + 1)")), modifiers: [.command, .option]) : nil)
        }
    }
}

// MARK: Single keys

extension Studio {
    /// Louppe's culling keys on both screens: F picks, D removes the pick, and V makes variations.
    /// The Russian letters on the same keys (а, в, м) work too, and Caps Lock is ignored.
    /// Returns whether the key was one of them.
    func press(_ key: String, _ modifiers: NSEvent.ModifierFlags) -> Bool {
        let modifiers = modifiers.intersection([.command, .option, .control, .shift])
        // ⌘= is ⌘+ without Shift, as in Photos.
        if key == "=", modifiers == .command { if canZoom(1) { zoom(1) }; return stage != .material }
        guard modifiers.subtracting(.shift).isEmpty, let id = commandTarget else { return false }
        switch key.lowercased() {
        case "f", "а": setPick(id, true)
        case "d", "в": setPick(id, false)
        case "v", "м": if canMakeVariations { makeVariations(of: id) }
        default: return false
        }
        return true
    }
}

/// Listens for those keys in its own window, wherever the focus is, except while text is being
/// edited or a panel or an alert is open.
struct KeyListener: NSViewRepresentable {
    let studio: Studio
    func makeNSView(context: Context) -> Listener { Listener(studio) }
    func updateNSView(_ view: Listener, context: Context) {}

    final class Listener: NSView {
        private let studio: Studio
        private var monitor: Any?
        init(_ studio: Studio) { self.studio = studio; super.init(frame: .zero) }
        required init?(coder: NSCoder) { fatalError() }
        deinit { stop() }
        private func stop() { if let monitor { NSEvent.removeMonitor(monitor) }; monitor = nil }
        override func viewDidMoveToWindow() {
            stop()
            guard window != nil else { return }
            monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] in self?.takes($0) == true ? nil : $0 }
        }
        func takes(_ event: NSEvent) -> Bool {
            guard let window, event.window === window, window.attachedSheet == nil,
                  (window.firstResponder as? NSText)?.isEditable != true, let key = event.charactersIgnoringModifiers else { return false }
            return studio.press(key, event.modifierFlags)
        }
    }
}
