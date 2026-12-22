import SwiftUI
import AppKit

/// Checks for what the interface does with work: kept previews, the selection, Original, the panels
/// and the messages.
@MainActor
enum InterfaceTests {
    static func check(_ condition: Bool, _ message: String) {
        guard condition else { fputs("FAIL: \(message)\n", stderr); exit(1) }
        print("PASS: \(message)")
    }
    static func wait(_ condition: () -> Bool) {
        if !SelfTest.settle(condition, step: 0.005) { check(false, "interface workflow settles") }
    }
    static func run(output: URL) throws {
        let root = output.appendingPathComponent("interface-\(UUID().uuidString.prefix(6))", isDirectory: true)
        let photos = root.appendingPathComponent("photos", isDirectory: true)
        try FileManager.default.createDirectory(at: photos, withIntermediateDirectories: true)
        for (i, material) in [Material.stripes, .dots, .rings].enumerated() {
            let layer = Layer(name: material.label, material: material, frequency: Double(5 + i * 3), ink: Ink(0.7 - Double(i) * 0.2, 0.25, 0.2 + Double(i) * 0.25))
            try Renderer.normalizedPNG(Renderer.pattern(layer, w: 600, h: 600)!, maximum: 600)!.write(to: photos.appendingPathComponent("\(material.label).png"))
        }
        let studio = Studio(restoreSource: false, starter: false)
        var seeds = RecipeRandom(seed: 3)
        studio.nextSeed = { seeds.next() }
        studio.pasteboard = NSPasteboard(name: NSPasteboard.Name("studio.meld.tests.\(UUID().uuidString)"))
        studio.setSourceFolder(photos)
        selection(studio)
        folder(studio, photos: photos, root: root)
        try adjusted(studio, root: root)
        original(studio)
        try messages(studio, root: root)
        keys(studio)
        access(studio)
        contrast()
    }
    private static func make(_ studio: Studio, _ count: Int = 6) { studio.makeTrials(count: count); wait { !studio.makingTrials } }

    private static func selection(_ studio: Studio) {
        make(studio)
        check(studio.gridSelection == studio.orderedTrials[0].id, "the first preview of a new set is selected")
        let earlier = studio.orderedTrials[3].id
        studio.toggleFavourite(earlier); studio.gridSelection = earlier; studio.picksOnly = true
        make(studio)
        check(studio.gridSelection == studio.orderedTrials[0].id && studio.gridSelection != earlier && !studio.picksOnly, "a new set selects its own first preview, and Picks gives way to it")
        studio.makeVariations(of: earlier); studio.gridSelection = studio.orderedTrials[2].id
        let chosen = studio.gridSelection
        wait { !studio.makingTrials }
        check(studio.gridSelection == chosen, "a new row leaves a selection made meanwhile alone")
        studio.openTrial(earlier); studio.makeVariations(of: earlier); wait { !studio.makingTrials }
        check(studio.gridSelection == studio.orderedTrials[0].id && studio.trials.last!.group == studio.groups[0].id, "variations made in Refine are selected in the grid")
        studio.gridSelection = nil; studio.picksOnly = true
        check(studio.gridSelection == earlier, "without a selection the first visible preview is selected")
        studio.picksOnly = false
    }

    private static func folder(_ studio: Studio, photos: URL, root: URL) {
        let other = root.appendingPathComponent("elsewhere"), selected = studio.gridSelection, count = studio.trials.count
        studio.makeVariations(of: selected!); wait { studio.trialProgress > 0 }
        let row = studio.gridSelection
        studio.setSourceFolder(other)
        check(studio.makingTrials && studio.stage == .previews && studio.gridSelection == row && studio.sourceFolder == other, "choosing a folder leaves the grid, the selection and the row being made alone")
        wait { !studio.makingTrials }
        check(studio.trials.count == count + 12, "the row is finished")
        studio.openTrial(selected!); studio.setSourceFolder(photos)
        check(studio.stage == .refine && studio.activeTrialID == selected, "choosing a folder leaves the open preview alone")
        studio.showTrials()
    }

    private static func adjusted(_ studio: Studio, root: URL) throws {
        let edited = studio.orderedTrials.first { !studio.favouriteTrials.contains($0.id) }!.id, reset = studio.orderedTrials.last { !studio.favouriteTrials.contains($0.id) }!.id
        studio.openTrial(edited); studio.change("contrast") { $0.warp.contrast = 1.4 }
        check(!studio.canMakeTrials, "a new set can't be made in Refine")
        let before = studio.trials.map(\.id)
        studio.makeTrials(count: 6)
        check(studio.stage == .refine && !studio.makingTrials && studio.trials.map(\.id) == before, "the open preview is never replaced by a new set")
        // A slider can move without changing the picture.
        studio.undo(); let clean = studio.canReset
        while let pattern = studio.art.layers.first(where: { $0.material != .image }) { studio.selected = pattern.id; studio.remove() }
        studio.change("plain") { $0.effects.grain = 0; $0.structure.amount = 0.9 }; let plain = studio.art
        studio.setRefinement("pattern", value: 0.4)
        check(!clean && studio.art == plain && studio.refinement.pattern == 0.4 && studio.canReset, "a slider that moved can be reset, even if the picture didn't change")
        studio.resetActiveTrial(); check(!studio.canReset && studio.refinement == Refinement(), "and not once it is back")
        studio.change("contrast") { $0.warp.contrast = 1.4 }
        studio.openTrial(reset); studio.change("contrast") { $0.warp.contrast = 1.4 }; studio.resetActiveTrial(); studio.showTrials()
        let picks = studio.favouriteTrials
        make(studio)
        check(studio.trials.count == 6 + picks.count + 1 && picks.isSubset(of: Set(studio.trials.map(\.id))) && studio.trials.first { $0.id == edited }?.art.warp.contrast == 1.4,
              "a new set keeps picks and adjusted previews, and replaces one that was reset")

        // More previews than the session keeps: the oldest ones were adjusted or picked.
        let base = studio.trials[0]
        var many = SessionStore.Contents(groups: [TrialGroup(id: 1, title: "Many")], nextNumber: 261, nextGroup: 2)
        for number in 1...260 {
            var trial = Trial(number: number, style: base.generated, art: base.original, thumbnail: base.thumbnail)
            trial.group = 1
            if (6...10).contains(number) { trial.art.warp.contrast = 1.33 }
            many.trials.append(trial)
        }
        many.picks = Set(many.trials.prefix(5).map(\.id))
        let store = SessionStore(root.appendingPathComponent("home")); store.save(many) { _ in }; store.finish(); store.release()
        let again = SessionStore(root.appendingPathComponent("home")), restored = Studio(restoreSource: false, starter: false, session: again)
        check(restored.trials.map(\.number) == Array(1...10) + Array(61...260) && restored.trials.filter(\.adjusted).map(\.number) == Array(6...10) && restored.trials[7].art.warp.contrast == 1.33,
              "adjusted previews return after a relaunch, beyond the 200 other previews")
        check(restored.gridSelection == restored.orderedTrials[0].id, "a session saved without a selection opens with its first preview selected")
        restored.setSourceFolder(root.appendingPathComponent("photos"))
        var heard: [String] = []; restored.announce = { heard.append($0) }
        restored.openTrial(restored.trials[0].id); let reading = restored.readingPhotos; restored.stop()
        check(reading && !restored.readingPhotos && heard == ["Stopped reading photos"] && restored.stage == .previews, "stopping while photos are read is confirmed")
        make(restored, 3)
        check(restored.trials.count == 13 && restored.trials.filter(\.adjusted).count == 5, "a new set keeps adjusted previews of a restored session")
        again.release()
    }

    private static func original(_ studio: Studio) {
        let trial = studio.orderedTrials[0]
        studio.openTrial(trial.id)
        studio.change("still") { $0.warp.twist = 0; $0.warp.bulge = 0; $0.warp.contrast = 1.2 }
        let still = studio.art
        studio.moveWarpCentre(x: 0.2, y: 0.7)
        check(studio.art == still, "a click on the artwork changes nothing without twist or bulge")
        studio.change("twist") { $0.warp.twist = 1 }
        studio.moveWarpCentre(x: 0.2, y: 1.7)
        check(studio.art.warp.centerX == 0.2 && studio.art.warp.centerY == 1, "with twist it moves the centre")
        let turned = studio.art
        studio.showOriginal(true); studio.moveWarpCentre(x: 0.9, y: 0.9)
        check(studio.art == turned && studio.canvasLabel == "Original", "a click on the original picture is not an edit, and the canvas is labelled")
        for (name, edit) in [("a slider", { studio.setRefinement("colour", value: 0.5) }), ("undo", studio.undo), ("redo", studio.redo), ("a new pattern", { studio.addPattern(.dots) })] {
            studio.showOriginal(true); edit()
            check(!studio.comparing, "\(name) switches Original off")
        }
        studio.setStudy(.notan); studio.showOriginal(true)
        check(studio.canvasLabel == "Original · Notan", "Original and Notan are labelled together")
        studio.setStudy(.colour); studio.showOriginal(false); studio.showTrials()
        check(studio.canvasLabel == nil, "the picture in colour has no label")
    }

    private static func messages(_ studio: Studio, root: URL) throws {
        var heard: [String] = []
        let announce = studio.announce
        studio.announce = { heard.append($0) }
        let id = studio.orderedTrials[0].id, trial = studio.orderedTrials[0]
        func export(_ name: String) throws {
            let folder = root.appendingPathComponent(name, isDirectory: true)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            studio.exportTrials([trial], to: folder); wait { !studio.exportingTrials }
        }
        try export("one")
        let first = studio.result
        check(first?.text == "Exported 1 picture" && first?.files.allSatisfy { FileManager.default.fileExists(atPath: $0.path) } == true && heard == ["Exported 1 picture"],
              "an export leaves one message with its folder, announced once")
        studio.gridSelection = studio.orderedTrials[1].id; studio.openTrial(id)
        studio.change("contrast") { $0.warp.contrast = 1.1 }; studio.copyColour(Ink(0, 0, 0))
        check(studio.result == first && studio.confirmation == "Copied #000000", "looking, editing and copying leave the export message alone")
        studio.showTrials()
        studio.exportTrials([trial], to: root.appendingPathComponent("one")); let during = studio.result
        wait { !studio.exportingTrials }
        check(during == nil && studio.result != nil && studio.result != first, "the next export replaces the message")
        studio.makeVariations(of: id, count: 12)
        check(studio.result == nil, "a new row takes the export message away")
        heard = []; studio.stop()
        check(!studio.makingTrials && heard.count == 1 && heard[0].hasPrefix("Stopped") && studio.error == nil, "stopped work is announced once and is not a problem")
        heard = []; studio.setSourceFolder(root.appendingPathComponent("gone")); make(studio)
        check(studio.error?.choosesFolder == true && studio.error?.title.contains("gone") == true && heard.isEmpty, "a folder that can't be read is named, and can be chosen again")
        studio.error = nil; studio.setSourceFolder(root.appendingPathComponent("photos"))

        // Other work starts or Refine is left while an export panel is open.
        studio.makeTrials(count: 6); studio.exportTrials([trial], to: root)
        check(!studio.exportingTrials && studio.error != nil, "an export of picks that can't run says so")
        studio.stop(); studio.error = nil; studio.openTrial(id); studio.addPattern(.dots)
        check(studio.current!.opacity == studio.art.resetValue(\Layer.opacity, of: studio.current!, generated: trial.original), "an added pattern resets to the opacity it started with")
        var asked = studio.activeTrial!; asked.art = studio.art
        studio.showTrials(); let single = root.appendingPathComponent("asked.png"); studio.export(asked, to: single)
        studio.error = nil; studio.export(asked, to: single); let refused = studio.error != nil
        studio.error = nil; wait { !studio.exporting }
        check(refused && FileManager.default.fileExists(atPath: single.path) && studio.error == nil, "a picture is exported after Refine was left, and a second export at the same time is refused aloud")
        studio.openTrial(id); heard = []
        studio.importImages([root.appendingPathComponent("photos/Dots.png")]); wait { !studio.importing }
        check(heard == ["Added 1 image"], "added images are announced")
        studio.undo(); studio.undo(); studio.tab = .adjust; studio.showTrials(); studio.announce = announce

        // Session messages outlive other work.
        let home = root.appendingPathComponent("damaged"), session = home.appendingPathComponent("Session/session.json")
        try FileManager.default.createDirectory(at: session.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("{".utf8).write(to: session)
        let store = SessionStore(home), damaged = Studio(restoreSource: false, starter: false, session: store)
        let note = damaged.sessionNote
        heard = []; damaged.announce = { heard.append($0) }; damaged.windowOpened(); damaged.windowOpened()
        check(heard == [note], "a problem with the last session is announced once, when the window opens")
        damaged.setSourceFolder(root.appendingPathComponent("photos")); make(damaged); damaged.gridSelection = damaged.orderedTrials[2].id
        check(note != nil && damaged.sessionNote == note && damaged.error == nil, "a problem with the last session stays on screen, without an alert, while work goes on")
        let second = SessionStore(home), copy = Studio(restoreSource: false, starter: false, session: second)
        copy.setSourceFolder(root.appendingPathComponent("photos")); make(copy)
        check(copy.sessionProblem != nil && copy.sessionNote == nil, "a session that isn't saved says so for as long as that is true")
        damaged.startFresh(); heard = []
        try Data("{".utf8).write(to: session.deletingLastPathComponent().appendingPathComponent("previous.json")); damaged.bringBackSession()
        check(damaged.sessionNote != nil && heard == [damaged.sessionNote], "a problem with the previous session is announced")
        second.release(); store.release()
    }

    /// Real key events, given to the listener in a window that is never shown.
    private static func keys(_ studio: Studio) {
        let window = NSWindow(contentRect: CGRect(x: -30000, y: -30000, width: 300, height: 200), styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        let listener = KeyListener.Listener(studio), field = NSTextField(frame: CGRect(x: 0, y: 0, width: 100, height: 24))
        window.contentView!.addSubview(listener); window.contentView!.addSubview(field)
        func press(_ key: String, _ flags: NSEvent.ModifierFlags = [], in target: NSWindow? = nil) -> Bool {
            listener.takes(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: flags, timestamp: 0, windowNumber: (target ?? window).windowNumber, context: nil,
                                            characters: key, charactersIgnoringModifiers: key, isARepeat: false, keyCode: 0)!)
        }
        let id = studio.orderedTrials[1].id
        studio.gridSelection = id; studio.setPick(id, false)
        for refining in [false, true] {
            if refining { studio.openTrial(id) }
            let place = refining ? "Refine" : "the grid"
            var states: [Bool] = []
            for (key, flags) in [("f", []), ("d", []), ("а", []), ("в", []), ("F", [.capsLock]), ("D", [.shift])] as [(String, NSEvent.ModifierFlags)] {
                check(press(key, flags), "\(key) is taken in \(place)"); states.append(studio.favouriteTrials.contains(id))
            }
            check(states == [true, false, true, false, true, false], "F picks and D removes the pick in \(place), also with Russian letters, Caps Lock and Shift")
            check(!press("f", .command) && !press("f", .control) && !press("x") && !studio.favouriteTrials.contains(id), "other keys and shortcuts pass through in \(place)")
        }
        window.makeFirstResponder(field)
        check((window.firstResponder as? NSText)?.isEditable == true && !press("f") && !press("d") && !press("v") && !studio.favouriteTrials.contains(id) && !studio.makingTrials, "F, D and V are typed while text is being edited")
        window.makeFirstResponder(nil)
        let other = NSWindow(contentRect: CGRect(x: -30000, y: -30000, width: 100, height: 100), styleMask: [.titled], backing: .buffered, defer: false)
        other.isReleasedWhenClosed = false
        check(!press("f", in: other), "keys in another window, such as a panel, are left alone")
        window.beginSheet(other)
        check(window.attachedSheet === other && !press("f"), "keys are left alone while a sheet is open"); window.endSheet(other); wait { window.attachedSheet == nil }
        window.makeFirstResponder(nil) // Closing the sheet returned it to the text field.
        let zooms = studio.canvasZoom.count, size = studio.thumbnailSize
        check(press("=", .command) && studio.canvasZoom.count == zooms + 1 && studio.canvasZoom.step == 1 && studio.thumbnailSize == size, "zooming in Refine changes the picture and not the thumbnails")
        check(press("м") && studio.makingTrials && studio.stage == .previews, "V makes variations of the open preview")
        studio.stop(); window.close()
    }

    /// What agents and assistive apps rely on, read from the real interface in a window that is never
    /// shown. The identifiers are listed in docs/DEVELOPMENT.md and must not change.
    private static func access(_ studio: Studio) {
        NSApp.perform(NSSelectorFromString("accessibilitySetValue:forAttribute:"), with: true, with: "AXEnhancedUserInterface") // SwiftUI builds its tree on demand.
        let window = NSWindow(contentRect: CGRect(x: -30000, y: -30000, width: 1280, height: 820), styleMask: [.titled, .resizable], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        let host = NSHostingView(rootView: StudioView(studio: studio)); host.sceneBridgingOptions = [.toolbars, .title]; host.sizingOptions = [.minSize]
        window.contentView = host
        func get(_ item: NSObject, _ name: String) -> Any? { item.responds(to: Selector((name))) ? item.perform(Selector((name)))?.takeUnretainedValue() : nil }
        func items(_ parent: NSObject) -> [NSObject] { [parent] + ((get(parent, "accessibilityChildren") as? [NSObject]) ?? []).flatMap(items) }
        func find(_ id: String) -> [NSObject] { items(window).filter { get($0, "accessibilityIdentifier") as? String == id } }
        func missing(_ ids: [String]) -> [String] {
            let deadline = Date().addingTimeInterval(5)
            var left = ids
            repeat { RunLoop.main.run(until: Date().addingTimeInterval(0.05)); left = ids.filter { find($0).isEmpty } } while !left.isEmpty && Date() < deadline
            return left
        }
        func name(_ id: String) -> String? { find(id).first.flatMap { get($0, "accessibilityLabel") as? String } }
        func act(_ id: String, _ action: String) -> Bool {
            (find(id).first.flatMap { get($0, "accessibilityCustomActions") as? [NSAccessibilityCustomAction] } ?? []).first { $0.name == action }.map { action in
                if let handler = action.handler { return handler() }
                _ = action.target?.perform(action.selector, with: action); return true
            } ?? false
        }
        let trial = studio.orderedTrials[0], cell = "preview-\(trial.number)"
        var gone = missing([cell, "pick-\(trial.number)", "set-\(trial.group)", "folder", "filter", "status", "make", "variations", "export"])
        check(gone.isEmpty && name(cell) == "Preview \(trial.title)" && find("message-bar").isEmpty == !studio.hasMessage, "the grid's previews and controls have their identifiers and names \(gone)")
        studio.setPick(trial.id, false)
        check(act(cell, "Add to Picks") && studio.favouriteTrials.contains(trial.id) && act(cell, "Refine") && studio.activeTrialID == trial.id, "a preview can be picked and refined by name")
        gone = missing(["previews", "previous", "next", "undo", "redo", "original", "inspector", "pick", "variations", "export", "status", "canvas", "zoom-fit", "slider-zoom",
                        "tabs", "tab-adjust", "tab-canvas", "tab-layer", "slider-distortion", "slider-pattern", "slider-colour", "slider-contrast", "reset-to-original", "view", "copy-palette", "palette-1"])
        check(gone.isEmpty && name("slider-contrast") == "Contrast", "Refine and its Adjust tab have their identifiers and names \(gone)")
        let contrast = trial.original.warp.contrast
        studio.setRefinement("contrast", value: contrast + 0.3)
        check(act("slider-contrast", "Reset") && studio.art.warp.contrast == contrast, "a slider can be reset by name")
        studio.change("open two groups") { $0.warp.twist = 1; $0.effects.grain = 0.1 }; studio.tab = .canvas
        gone = missing(["format", "group-structure", "group-distortion", "distort-flow", "slider-twist", "group-colour", "slider-saturation", "canvas-colour", "recolour", "group-mirror", "group-blur", "remove-all-effects"])
        check(gone.isEmpty && find("group-distortion").count == 1 && find("slider-twist").count == 1, "the Canvas tab has its identifiers, each once \(gone)")
        studio.tab = .layer
        gone = missing(["add-images", "add-dots", "layer-name", "blend", "slider-opacity", "group-placement"])
        check(gone.isEmpty, "the Layer tab and the sidebar have their identifiers \(gone)")
        window.close(); studio.showTrials()
    }

    private static func contrast() {
        for name in [NSAppearance.Name.aqua, .darkAqua, .accessibilityHighContrastAqua, .accessibilityHighContrastDarkAqua] {
            var parts: [Double] = []
            NSAppearance(named: name)!.performAsCurrentDrawingAppearance {
                let colour = NSColor(Color.meldFill).usingColorSpace(.sRGB)!
                parts = [colour.redComponent, colour.greenComponent, colour.blueComponent].map { $0 <= 0.04045 ? $0 / 12.92 : pow(($0 + 0.055) / 1.055, 2.4) }
            }
            let ratio = 1.05 / (0.2126 * parts[0] + 0.7152 * parts[1] + 0.0722 * parts[2] + 0.05)
            check(ratio >= 4.5, "white on the teal fill has a contrast of \(String(format: "%.1f", ratio)):1 in \(name.rawValue)")
        }
    }
}
