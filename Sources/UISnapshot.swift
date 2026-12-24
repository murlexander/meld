import AppKit
import SwiftUI

/// `Meld --ui-snapshot <output> <source folder>` photographs the real interface in a window behind
/// all others, without activating the app or moving focus, and writes one PNG per stage.
@MainActor
enum UISnapshot {
    static func run() {
        setbuf(stdout, nil)
        let args = CommandLine.arguments
        guard let i = args.firstIndex(of: "--ui-snapshot"), i + 2 < args.count else {
            fputs("usage: Meld --ui-snapshot <output> <source folder>\n", stderr); exit(2)
        }
        let output = URL(fileURLWithPath: args[i + 1], isDirectory: true)
        let source = URL(fileURLWithPath: args[i + 2], isDirectory: true)
        try? FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        func pump(_ seconds: TimeInterval) { RunLoop.main.run(until: Date().addingTimeInterval(seconds)) }
        func wait(_ condition: () -> Bool) {
            let deadline = Date().addingTimeInterval(120)
            while !condition() && Date() < deadline { pump(0.01) }
        }
        let studio = Studio(restoreSource: false, starter: false)
        // Fixed seeds, so captures from different builds show the same previews.
        var seeds = RecipeRandom(seed: 1)
        studio.nextSeed = { seeds.next() }
        studio.pasteboard = NSPasteboard(name: NSPasteboard.Name("studio.meld.snapshot"))
        let window = NSWindow(contentRect: CGRect(x: -30000, y: -30000, width: 1280, height: 820),
                              styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView], backing: .buffered, defer: false)
        window.titlebarAppearsTransparent = false
        window.toolbarStyle = .unified
        window.titleVisibility = .hidden // As the app's own window style does.
        let host = NSHostingView(rootView: StudioView(studio: studio))
        host.sceneBridgingOptions = [.toolbars, .title]; host.sizingOptions = [.minSize]
        window.contentView = host
        window.setFrame(CGRect(x: -30000, y: -30000, width: 1280, height: 820), display: false)
        window.orderBack(nil)
        let regularFrame = window.frame
        func snap(_ name: String, appearance: NSAppearance.Name = .aqua, settle: TimeInterval = 0.6) {
            app.appearance = NSAppearance(named: appearance); window.appearance = app.appearance
            pump(settle)
            photograph(window, name)
        }
        func both(_ name: String) { snap(name); snap("\(name)-dark", appearance: .darkAqua) }
        /// What the window server shows for a window, wherever the window is.
        func photograph(_ window: NSWindow, _ name: String) {
            let url = output.appendingPathComponent("\(name).png"), camera = Process()
            camera.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
            camera.arguments = ["-x", "-o", "-l\(window.windowNumber)", url.path]
            try? FileManager.default.removeItem(at: url) // An old picture must not pass for a new one.
            do { try camera.run() } catch { fputs("screencapture didn’t start: \(error.localizedDescription)\n", stderr); exit(1) }
            while camera.isRunning { pump(0.02) }
            guard camera.terminationStatus == 0, FileManager.default.fileExists(atPath: url.path) else {
                fputs("screencapture couldn’t photograph the window for \(url.lastPathComponent). Allow Screen Recording for the app that runs this command.\n", stderr); exit(1)
            }
            print("wrote \(url.lastPathComponent) \(Int(window.frame.width))×\(Int(window.frame.height))")
        }
        /// Draws a view that is only part of a system panel.
        func draw(_ view: NSView, _ name: String) {
            guard let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { return }
            view.cacheDisplay(in: view.bounds, to: rep)
            let url = output.appendingPathComponent("\(name).png")
            try? rep.representation(using: .png, properties: [:])?.write(to: url)
            print("wrote \(url.lastPathComponent)")
        }
        /// Session recovery, with a session folder of its own. The photo paths are changed in the saved
        /// file to a drive that isn't connected, so no photograph is moved.
        func sessions() {
            let home = output.appendingPathComponent("session-\(UUID().uuidString.prefix(6))", isDirectory: true), file = home.appendingPathComponent("Session/session.json")
            func open() -> (Studio, SessionStore) {
                let store = SessionStore(home), studio = Studio(restoreSource: false, starter: false, session: store)
                let host = NSHostingView(rootView: StudioView(studio: studio))
                host.sceneBridgingOptions = [.toolbars, .title]; host.sizingOptions = [.minSize]
                window.toolbar = nil // A new launch has no toolbar left from the last one.
                window.contentView = host; window.setFrame(regularFrame, display: false)
                return (studio, store)
            }
            var (studio, store) = open()
            studio.nextSeed = { seeds.next() }
            studio.setSourceFolder(source)
            studio.makeTrials(); wait { !studio.makingTrials }
            for i in [1, 4, 9] { studio.toggleFavourite(studio.trials[i].id) }
            studio.makeTrials(); wait { !studio.makingTrials }
            for i in [0, 2] { studio.toggleFavourite(studio.orderedTrials[i].id) }
            studio.openTrial(studio.orderedTrials[2].id); studio.setRefinement("distortion", value: 1.4)
            studio.saveNow(); store.release()
            (studio, store) = open(); both("10-restored")
            let (second, copy) = open(); both("11-second-copy-start")
            second.setSourceFolder(source); second.makeTrials(count: 12); wait { !second.makingTrials }
            both("11-second-copy")
            second.openTrial(second.trials[0].id); wait { !second.rendering }; both("11-second-copy-refine"); copy.release()
            store.release()
            // One photograph of the first pick is on an unplugged drive.
            let photo = studio.orderedTrials[0].art.layers.compactMap(\.sourcePath)[0], away = "/Volumes/Travel SSD/2026/\((photo as NSString).lastPathComponent)"
            if let text = try? String(contentsOf: file, encoding: .utf8) { try? text.replacingOccurrences(of: "\"\(photo)\"", with: "\"\(away)\"").write(to: file, atomically: true, encoding: .utf8) }
            (studio, store) = open(); pump(0.3)
            studio.openTrial(studio.orderedTrials[0].id); wait { studio.error != nil }
            pump(1)
            for (name, appearance) in [("12-missing-photo-message", NSAppearance.Name.aqua), ("12-missing-photo-message-dark", .darkAqua)] {
                guard let sheet = window.attachedSheet else { print("no message window"); break }
                window.appearance = NSAppearance(named: appearance); sheet.appearance = window.appearance; pump(0.6)
                photograph(window, name) // With the sheet attached to it.
            }
            studio.error = nil; pump(0.6)
            both("12-missing-photo")
            studio.startFresh(); both("13-start-fresh")
            store.release()
            // A session that can't be read is set aside, and the bar says so.
            try? Data("{".utf8).write(to: file)
            (studio, store) = open(); both("14-session-problem"); store.release()
            try? FileManager.default.removeItem(at: home)
        }
        /// The Live window, with the performance moved on by hand, because nothing refreshes behind the screen.
        func live() {
            LiveSession.shelf = output.appendingPathComponent("unsaved", isDirectory: true) // Not in the owner's Library.
            guard let session = try? studio.liveSession(display: nil) else { print("Live can’t play here"); return }
            session.window.setFrame(CGRect(x: -30000, y: -30000, width: 1280, height: 720), display: false); session.window.orderBack(nil)
            func play(_ seconds: Double) { for _ in 0..<Int(seconds * 30) { session.screen.step(1 / 30); pump(0.004) } }
            wait { session.screen.step(1 / 30); return !session.titles.isEmpty }
            play(16); photograph(session.window, "15-live")
            session.screen.moved?(); play(1); photograph(session.window, "15-live-controls")
            session.act(.cue(.hold)); for _ in 0..<3 { session.act(.cue(.wilder)) }
            session.controls.say(LiveSound.Problem.refused.localizedDescription); play(1); photograph(session.window, "15-live-message")
            // Over pure white, which is the hardest to read on.
            let white = NSView(frame: session.screen.bounds); white.wantsLayer = true; white.layer?.backgroundColor = .white; white.autoresizingMask = [.width, .height]
            session.screen.addSubview(white, positioned: .below, relativeTo: nil); session.controls.wake(); play(1); photograph(session.window, "15-live-white"); white.removeFromSuperview()
            session.window.setContentSize(session.window.contentMinSize); session.controls.wake(); play(1); photograph(session.window, "15-live-minimum")
            session.end()
        }
        if args.contains("--live-only") {
            studio.setSourceFolder(source); wait { studio.canPlayLive }
            both("1-material-live"); live(); window.close(); exit(0)
        }
        func resize(_ width: CGFloat, _ height: CGFloat) { window.setContentSize(CGSize(width: width, height: height)) }
        both("0-start-without-folder")
        studio.setSourceFolder(source)
        both("1-material")
        studio.makeTrials()
        snap("1a-generating", settle: 0.05); snap("1a-generating-dark", appearance: .darkAqua, settle: 0.05)
        wait { !studio.makingTrials }
        guard studio.trials.count >= 10 else { fputs("The source folder produced too few previews\n", stderr); exit(1) }
        studio.picksOnly = true
        both("1b-no-picks")
        studio.picksOnly = false
        studio.toggleFavourite(studio.trials[2].id); studio.toggleFavourite(studio.trials[9].id)
        studio.makeTrials(); wait { !studio.makingTrials }
        pump(4) // The confirmation gives way to the counts.
        both("2-previews")
        studio.makeVariations(of: studio.orderedTrials[1].id); wait { !studio.makingTrials }
        both("3-variations")
        studio.makeVariations(of: studio.orderedTrials[0].id, focus: .colour); wait { !studio.makingTrials }
        both("3-colour-variations")
        resize(900, 600)
        both("3a-minimum")
        window.setFrame(regularFrame, display: false)
        studio.picksOnly = true
        both("3b-picks-only")
        studio.picksOnly = false
        studio.exportTrials(studio.trials, to: output)
        snap("3c-exporting")
        studio.cancelTrialExport(); wait { !studio.exportingTrials }
        both("3d-export-status")
        // The size pop-up shown inside the export panels, which can't be captured themselves.
        let picker = ExportSize.picker(selected: .large).view
        for (name, appearance) in [("3e-export-size", NSAppearance.Name.aqua), ("3e-export-size-dark", .darkAqua)] {
            let panel = NSWindow(contentRect: CGRect(origin: CGPoint(x: -30000, y: -30000), size: picker.frame.size), styleMask: [.titled], backing: .buffered, defer: false)
            panel.isReleasedWhenClosed = false
            panel.appearance = NSAppearance(named: appearance); panel.contentView = picker; panel.orderBack(nil)
            pump(0.2); draw(picker.superview ?? picker, name); panel.close()
        }
        studio.openTrial(studio.orderedTrials[0].id); wait { !studio.rendering }
        both("3f-export-status-refine")
        studio.result = nil
        snap("4-refine"); snap("6-refine-dark", appearance: .darkAqua)
        studio.setRefinement("colour", value: 1.6); studio.showOriginal(true); wait { !studio.rendering }
        both("4a-refine-original")
        studio.showOriginal(false); studio.resetActiveTrial(); studio.setStudy(.notan); wait { !studio.rendering }
        snap("5-refine-notan"); snap("5-refine-notan-dark", appearance: .darkAqua)
        studio.setStudy(.colour); wait { !studio.rendering }
        studio.showTrials()
        snap("7-back-to-previews")
        // The whole canvas and a masked layer, for a preview with whole-image stages.
        studio.tab = .canvas
        let staged = studio.orderedTrials.first { t in t.art.layers.contains { $0.mask != .none } && t.art.effects.colour != .none }
            ?? studio.orderedTrials.first { t in t.art.layers.contains { $0.mask != .none } } ?? studio.orderedTrials[0]
        studio.openTrial(staged.id); wait { !studio.rendering }
        both("9-canvas")
        window.setFrame(CGRect(x: -30000, y: -30000, width: 1280, height: 1500), display: false)
        both("9a-more-controls-canvas")
        for kind in [StructureKind.halftone, .slits, .mosaic] {
            guard let trial = studio.orderedTrials.first(where: { $0.art.structure.kind == kind }) else { continue }
            studio.openTrial(trial.id); wait { !studio.rendering }
            both("9c-structure-\(kind.rawValue)")
        }
        resize(900, 600)
        both("9d-more-controls-minimum")
        window.setFrame(regularFrame, display: false)
        studio.openTrial(staged.id); wait { !studio.rendering }
        if let masked = staged.art.layers.first(where: { $0.mask != .none }) { studio.selected = masked.id }
        studio.tab = .layer
        both("9b-more-controls-layer")
        resize(900, 600)
        both("9e-layer-minimum")
        print("window with every panel at the minimum: \(window.frame.size)")
        studio.showTrials(); studio.tab = .adjust; studio.layersShown = false
        window.setFrame(regularFrame, display: false)
        live()
        sessions()
        window.close()
        exit(0)
    }
}
