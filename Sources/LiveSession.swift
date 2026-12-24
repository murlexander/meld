import AppKit
import AVFoundation
import os
import SwiftUI
import UniformTypeIdentifiers

/// One performance in a window: it draws, listens, plays music, takes keys and can be saved.
@MainActor
final class LiveSession: NSObject, NSWindowDelegate, AVAudioPlayerDelegate {
    /// What is played, as it is written in a performance file.
    struct Program {
        var settings = LiveSettings(), cues: [LiveCueAt] = [], starts: [LiveStart] = [], played = 0.0, folder: String?, photographs: [URL] = []
        /// Made when a performance is saved, because a recipe card reads its photographs once more.
        var recipes: () throws -> [RecipeCard] = { [] }
    }
    enum Sound: Equatable { case off, microphone, file(URL) }

    /// The performance in the app. There is one at a time.
    static private(set) var current: LiveSession?
    let program: Program, screen: LiveScreen, controls = LiveControls(), window: LiveWindow
    private let player: LivePlayer
    private(set) var sound = Sound.off
    private var lastSound = Sound.microphone
    private var music: AVAudioPlayer?
    /// Every stretch of music so far, for the performance file. The last one is open while music plays.
    private(set) var parts: [LivePerformance.Part] = []
    /// The music of an earlier performance, which is only played along, and the stretch that plays now.
    private let along: [LivePerformance.Part]
    private var alongPart = -1
    /// Where this performance was kept when it ended without being saved.
    private(set) var kept: URL?
    private var savedAt = -1.0
    private let awake: NSObjectProtocol
    private var ended = false
    var whenEnded: ((LiveSession) -> Void)?

    /// `heard` is what an earlier performance heard, and `parts` the music that is played along with it.
    /// `sound` is a file that Live plays and listens to from the start.
    init(_ program: Program, material: (Double) -> LiveMaterial, renderer: LiveRenderer, ratio: Double, sound track: LiveSound.Track? = nil, parts: [LivePerformance.Part] = [], heard: [LiveHearing]? = nil, muted: Bool = false) {
        self.program = program; along = heard == nil ? [] : parts
        awake = ProcessInfo.processInfo.beginActivity(options: [.userInitiated, .idleDisplaySleepDisabled], reason: "Meld is playing Live")
        player = LivePlayer(program.settings, material: material(ratio), cues: program.cues, starts: program.starts, played: program.played, input: heard.map { .record($0) } ?? .none, waits: false)
        screen = LiveScreen(player: player, renderer: renderer)
        window = LiveWindow(contentRect: CGRect(x: 0, y: 0, width: 1280, height: (1280 / ratio).rounded()), styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView], backing: .buffered, defer: true)
        super.init()
        window.isReleasedWhenClosed = false; window.delegate = self; window.title = "Meld Live"
        window.titleVisibility = .hidden; window.titlebarAppearsTransparent = true; window.backgroundColor = .black
        window.appearance = NSAppearance(named: .darkAqua); window.collectionBehavior = [.fullScreenPrimary]; window.contentMinSize = CGSize(width: 480, height: 270)
        window.contentView = screen
        let host = NSHostingView(rootView: LiveBar(controls: controls)); host.translatesAutoresizingMaskIntoConstraints = false
        screen.addSubview(host)
        NSLayoutConstraint.activate([host.centerXAnchor.constraint(equalTo: screen.centerXAnchor), host.bottomAnchor.constraint(equalTo: screen.bottomAnchor)])
        window.key = { [weak self] in self?.press($0) ?? false }
        screen.moved = { [weak self] in self?.controls.wake() }
        screen.stepped = { [weak self] in self?.follow() }
        controls.act = { [weak self] in self?.act($0) }
        controls.changed = { [weak self] shown in self?.showTitle(shown) }
        screen.failed = { [weak self] in self?.controls.say($0) }
        if let track, heard == nil {
            sound = .file(track.file); lastSound = sound; load(track.file)
            player.listen(to: .file(track, clock: musicClock))
            if muted { player.startMuted() }
        }
        follow()
    }

    // MARK: The window

    /// Opens on another display than Meld's own if there is one, such as a projector, and fills it.
    static var display: NSScreen? { let own = NSApp.mainWindow?.screen ?? NSScreen.main; return NSScreen.screens.first { $0 != own } ?? own }
    func open(fullScreen: Bool = true) {
        if let display = Self.display {
            let room = display.visibleFrame, width = min(1280, room.width * 0.8), size = CGSize(width: width, height: width * 9 / 16)
            window.setFrame(CGRect(x: room.midX - size.width / 2, y: room.midY - size.height / 2, width: size.width, height: size.height), display: false)
        }
        Self.current = self
        window.makeKeyAndOrderFront(nil)
        if fullScreen { window.toggleFullScreen(nil) }
        screen.run()
    }
    func end() {
        guard !ended else { return }
        ended = true
        screen.stop(); player.end(); stopSound(); controls.act = nil; window.delegate = nil
        ProcessInfo.processInfo.endActivity(awake)
        NSCursor.setHiddenUntilMouseMoves(false)
        window.close()
        keep()
        if Self.current === self { Self.current = nil }
        whenEnded?(self)
    }
    func windowWillClose(_ notification: Notification) { end() }
    private func showTitle(_ shown: Bool) {
        // The three window buttons come and go with the controls.
        let bar = window.standardWindowButton(.closeButton)?.superview
        NSAnimationContext.runAnimationGroup { $0.duration = 0.25; bar?.animator().alphaValue = shown || window.styleMask.contains(.fullScreen) ? 1 : 0 }
        if !shown, window.isKeyWindow { NSCursor.setHiddenUntilMouseMoves(true) }
    }

    // MARK: Keys and buttons

    /// By the place of the key, so it works with every keyboard layout.
    private func press(_ event: NSEvent) -> Bool {
        let command = event.modifierFlags.intersection([.command, .control, .option])
        if command == .command {
            switch event.keyCode {
            case 1: act(.save); return true
            case 13: end(); return true
            default: return false
            }
        }
        guard command.isEmpty else { return false }
        // Only wilder and calmer go on while a key is held down.
        if event.isARepeat, [124, 45, 49, 35, 11, 1, 3].contains(event.keyCode) { return true }
        switch event.keyCode {
        case 124, 45: act(.cue(.next))
        case 49: act(.cue(.hold))
        case 125: act(.cue(.calmer))
        case 126: act(.cue(.wilder))
        case 35: act(.cue(.palette))
        case 11: act(.cue(.black))
        case 1: act(.cue(.sound))
        case 3: window.toggleFullScreen(nil)
        case 53: end()
        default: return false
        }
        return true
    }
    func act(_ action: LiveControls.Action) {
        switch action {
        case .cue(.sound):
            // The microphone is let go when it isn't used. Music only pauses.
            if case .file = sound, player.hasFile { player.press(.sound) }
            else { listen(to: sound == .off ? lastSound : .off) }
        case .cue(let cue): player.press(cue)
        case .listen(let new): listen(to: new)
        case .chooseMusic: chooseMusic()
        case .save: save()
        case .end: end(); return
        }
        follow()
    }
    /// Takes over what changed, also through cues that were given beforehand.
    private func follow() {
        let show = player.show!
        controls.update(held: show.held, black: show.black, wild: show.wild, sound: sound, listening: player.listening)
        if player.playsRecord { playAlong(show.time) }
        else if let music {
            if player.listening != music.isPlaying { if player.listening { music.play() } else { music.pause() } }
            note(show.time, player.listening ? music : nil)
        }
        if let news = player.takeNews() { controls.say(news) }
    }
    /// What went wrong with the photographs, for the answer of the command.
    var complaints: [String] { player.complaints }

    // MARK: Sound

    private var musicClock: () -> Double { { [weak music] in music?.currentTime ?? 0 } }
    private func load(_ file: URL) {
        music = try? AVAudioPlayer(contentsOf: file)
        music?.numberOfLoops = -1; music?.volume = Self.silent ? 0 : 1; music?.prepareToPlay()
    }
    /// Keeps the record of the music true: a stretch ends with a pause, and also when the display was held
    /// up and the music went on without the picture.
    private func note(_ time: Double, _ playing: AVAudioPlayer?) {
        if let last = parts.last, last.until == nil {
            if let playing, playing.url?.path == last.file, playing.duration > 0 {
                let apart = abs((last.from + time - last.at).truncatingRemainder(dividingBy: playing.duration) - playing.currentTime)
                if min(apart, playing.duration - apart) < 0.12 { return }
            }
            if time > last.at { parts[parts.count - 1].until = time } else { parts.removeLast() }
        }
        if let playing, let file = playing.url { parts.append(.init(file: file.path, at: time, from: playing.currentTime)) }
    }
    private func playAlong(_ time: Double) {
        let now = along.lastIndex { $0.at <= time && time < $0.until ?? .infinity } ?? -1
        guard now != alongPart else { return }
        alongPart = now
        guard now >= 0 else { music?.pause(); return }
        let part = along[now], file = URL(fileURLWithPath: part.file)
        if music?.url?.path != file.path { load(file) }
        if let music, music.duration > 0 { music.currentTime = (part.from + time - part.at).truncatingRemainder(dividingBy: music.duration); music.play() }
    }
    private func stopSound() {
        if music != nil, !player.playsRecord { note(player.show.time, nil) }
        player.listen(to: .none); music?.stop(); music = nil; sound = .off
    }
    func listen(to new: Sound) {
        guard new != sound else { return }
        switch new {
        case .off: stopSound()
        case .microphone:
            LiveSound.Microphone.ask { [weak self] allowed in
                guard let self, !self.ended else { return }
                do {
                    guard allowed else { throw LiveSound.Problem.refused }
                    let microphone = LiveSound.Microphone(); try microphone.start()
                    microphone.trouble = { [weak self] in self?.controls.say($0) }
                    self.stopSound(); self.player.listen(to: .microphone(microphone)); self.sound = .microphone; self.lastSound = .microphone
                } catch { self.controls.say(error.localizedDescription) }
                self.follow()
            }
        case .file(let url):
            do {
                let track = try LiveSound.Track(url)
                stopSound(); load(url)
                player.listen(to: .file(track, clock: musicClock)); sound = new; lastSound = new
            } catch { controls.say(error.localizedDescription) }
        }
        follow()
    }
    private func chooseMusic() {
        let panel = NSOpenPanel(); panel.allowedContentTypes = [.audio]; panel.prompt = "Play"; panel.message = "Choose the music that Live plays and follows"
        panel.beginSheetModal(for: window) { [weak self] response in
            if response == .OK, let url = panel.url { self?.listen(to: .file(url)) }
        }
    }

    // MARK: Saving

    func record() throws -> LivePerformance {
        let size = screen.shownSize
        var record = LivePerformance(seconds: max(1, player.show.time), settings: program.settings, shape: [size.width, size.height])
        if program.photographs.isEmpty { record.recipes = try program.recipes() }
        else { record.folder = program.folder; record.photographs = LivePerformance.photographs(program.photographs) }
        // What was heard already says when Live listened.
        record.cues = player.show.log.filter { $0.cue != .sound }
        record.starts = player.starts
        var parts = player.playsRecord ? along.filter { $0.at < record.seconds } : self.parts
        if let last = parts.last, last.until == nil { parts[parts.count - 1].until = max(record.seconds, last.at + 0.01) }
        if player.heard.contains(where: { $0 != .none }) { record.sound = .init(heard: LivePerformance.pack(player.heard), parts: parts.isEmpty ? nil : parts) }
        return record
    }
    /// Where a performance stays that nobody saved. The last ten are there.
    static var shelf = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("Meld Live", isDirectory: true)
    /// For tests, which make no sound.
    static var silent = false
    /// Ending takes one key, so what was played is kept, unless it was saved a moment ago or hardly began.
    private func keep() {
        let time = player.show.time, files = FileManager.default, folder = Self.shelf
        guard time >= 20, savedAt < 0 || time - savedAt > 10, player.show.index >= 0 else { return }
        do {
            try files.createDirectory(at: folder, withIntermediateDirectories: true)
            let new = folder.appendingPathComponent(Self.name(with: "HH.mm.ss"))
            try record().data().write(to: new, options: .atomic); kept = new
            // The names sort by date.
            let all = try files.contentsOfDirectory(atPath: folder.path).filter { $0.hasPrefix("Meld Live ") && $0.hasSuffix(".performance.json") }.sorted()
            for old in all.dropLast(10) { try? files.removeItem(at: folder.appendingPathComponent(old)) }
        } catch { LiveScreen.log.error("The performance wasn’t kept: \(error.localizedDescription, privacy: .public)") }
    }
    private static func name(with time: String) -> String {
        let day = DateFormatter(); day.locale = Locale(identifier: "en_US_POSIX"); day.dateFormat = "yyyy-MM-dd " + time
        return "Meld Live \(day.string(from: Date())).performance.json"
    }
    private func save() {
        let made: LivePerformance
        do { made = try record() } catch { controls.say(error.localizedDescription); return }
        let panel = NSSavePanel(), time = player.show.time
        panel.nameFieldStringValue = Self.name(with: "HH.mm")
        panel.message = "Saves what was played until now. “meld live” plays the file again or makes a video from it."
        panel.beginSheetModal(for: window) { [weak self] response in
            guard response == .OK, let url = panel.url else { return }
            do { try made.data().write(to: url, options: .atomic); self?.savedAt = time; self?.controls.say("Saved \(url.lastPathComponent)") }
            catch { self?.controls.say("The performance wasn’t saved. \(error.localizedDescription)") }
        }
    }
    var titles: [String] { player.titles }
    var seconds: Double { player.show.time }
    var seedUsed: UInt64 { program.settings.seed }
}

@MainActor extension Studio {
    var canPlayLive: Bool { (sourceFolder != nil || !favouriteTrials.isEmpty) && !makingTrials && !exportingTrials && !exporting && !materialsBusy }
    /// Plays the picks, or the folder if there are none.
    func playLive() {
        guard canPlayLive, LiveSession.current == nil else { return }
        storeActiveTrial()
        do {
            let session = try liveSession(display: LiveSession.display)
            session.whenEnded = { [weak self] session in
                if let kept = session.kept { self?.result = ExportResult(text: "Live has ended. The performance is kept until ten newer ones have been played.", files: [kept]) }
            }
            session.open()
        }
        catch { self.error = Problem(title: "Live can’t play", message: error.localizedDescription) }
    }
    /// The session, without its window on screen.
    func liveSession(display: NSScreen?) throws -> LiveSession {
        let ratio = display.map { $0.frame.width / $0.frame.height } ?? 16 / 9, renderer = try LiveRenderer()
        let slow = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion, settings = LiveSettings(seed: nextSeed() % 1_000_000, slow: slow)
        let picks = trials.filter { favouriteTrials.contains($0.id) }
        guard picks.isEmpty else {
            // Restored picks read their photographs when their turn comes.
            let photos = photoReader()
            let entries = picks.map { pick in LivePictures.Entry(title: pick.title) { try photos.filled(pick).art } }
            let program = LiveSession.Program(settings: settings, recipes: {
                let hashes = SourceHashes()
                return picks.map { RecipeCard($0, output: .init(file: "", width: 0, height: 0), hashes: hashes) }
            })
            return LiveSession(program, material: { LivePictures(entries, seed: settings.seed, ratio: $0, renderer: renderer) }, renderer: renderer, ratio: ratio)
        }
        guard let folder = sourceFolder else { throw LiveProblem.missing("Choose a folder of photographs first.") }
        let photographs = try MaterialLoader.scan(folder).urls
        guard !photographs.isEmpty else { throw LiveProblem.missing("There are no photographs in \(folder.lastPathComponent) or its subfolders.") }
        return LiveSession(LiveSession.Program(settings: settings, folder: folder.path, photographs: photographs),
                           material: { LiveFolder(photographs, name: folder.lastPathComponent, seed: settings.seed, ratio: $0, renderer: renderer) }, renderer: renderer, ratio: ratio)
    }
}

/// Takes the keys before anything else in the window.
final class LiveWindow: NSWindow {
    var key: ((NSEvent) -> Bool)?
    override func sendEvent(_ event: NSEvent) {
        if event.type == .keyDown, attachedSheet == nil, key?(event) == true { return }
        super.sendEvent(event)
    }
    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        attachedSheet == nil && event.modifierFlags.contains(.command) && key?(event) == true || super.performKeyEquivalent(with: event)
    }
}

/// The picture: one frame for each refresh of the display.
final class LiveScreen: NSView {
    private let player: LivePlayer, renderer: LiveRenderer
    private let metal = CAMetalLayer()
    private var link: CADisplayLink?, last: CFTimeInterval?, owed = 0.0
    private let free = DispatchSemaphore(value: 2)
    private var trackingArea: NSTrackingArea?
    var moved: (() -> Void)?, stepped: (() -> Void)?

    /// Milliseconds on the graphics card for the latest frames, and how many came too late.
    private(set) var drawing: [Double] = []
    private(set) var frames = 0, late = 0
    /// The share of the display's pixels that is drawn, each way. It goes down when the Mac is busy.
    private(set) var scale = 1.0
    private var recent: [Double] = [], calmSince = 0
    static let log = Logger(subsystem: "studio.meld.live", category: "live")
    /// Told once when nothing could be drawn for two seconds.
    var failed: ((String) -> Void)?
    /// Frames in a row that couldn't be drawn, when that began, and when the next one is tried.
    private(set) var failures = 0
    private var failingSince = 0.0, again = 0.0, told = false

    init(player: LivePlayer, renderer: LiveRenderer) {
        self.player = player; self.renderer = renderer
        super.init(frame: CGRect(x: 0, y: 0, width: 1280, height: 720))
        metal.device = renderer.device; metal.pixelFormat = LiveRenderer.shown; metal.framebufferOnly = true; metal.isOpaque = true
        metal.colorspace = CGColorSpace(name: CGColorSpace.sRGB); metal.backgroundColor = .black
        wantsLayer = true; layerContentsRedrawPolicy = .never
        setAccessibilityElement(true); setAccessibilityRole(.image); setAccessibilityLabel("Live picture"); setAccessibilityIdentifier("live-picture")
    }
    required init?(coder: NSCoder) { fatalError() }
    override func makeBackingLayer() -> CALayer { metal }
    override var acceptsFirstResponder: Bool { true }

    func run() {
        guard link == nil else { return }
        link = displayLink(target: self, selector: #selector(refresh)); link?.add(to: .main, forMode: .common)
    }
    func stop() { link?.invalidate(); link = nil }
    @objc private func refresh(_ link: CADisplayLink) {
        let now = link.targetTimestamp, gap = last.map { now - $0 } ?? 1 / 60
        if last != nil, gap > link.duration * 1.5 { late += 1 }
        last = now
        // After a pause the performance goes on where it was.
        step(min(gap, 0.1), interval: link.duration)
    }
    /// Moves on by `seconds` and draws.
    func step(_ seconds: Double, interval: Double = 1 / 60) { autoreleasepool { frame(seconds, interval) } }
    /// In a pool of its own, or every frame and the photographs in it would wait for the next event.
    private func frame(_ seconds: Double, _ interval: Double) {
        owed += seconds * Double(LiveShow.rate)
        player.advance(to: player.show.tick + Int(owed)); owed -= owed.rounded(.down)
        stepped?()
        guard window?.occlusionState.contains(.visible) != false || link == nil else { return }
        draw(seconds, interval)
    }
    var shownSize: (width: Int, height: Int) { (max(128, Int(metal.drawableSize.width)), max(128, Int(metal.drawableSize.height))) }
    private func draw(_ seconds: Double, _ interval: Double) {
        let points = bounds.size, density = window?.backingScaleFactor ?? 2, full = CGSize(width: (points.width * density).rounded(), height: (points.height * density).rounded())
        guard full.width >= 16, full.height >= 16, CACurrentMediaTime() >= again, free.wait(timeout: .now()) == .success else { return }
        if metal.drawableSize != full { metal.drawableSize = full; metal.contentsScale = density }
        guard let drawable = metal.nextDrawable(), let commands = renderer.queue.makeCommandBuffer() else { free.signal(); return }
        // Never more pixels than 4K has: a wall doesn't show them.
        let most = min(scale, 3840 / max(full.width, full.height)), width = max(16, Int(full.width * most) / 2 * 2), height = max(16, Int(full.height * most) / 2 * 2)
        do { try renderer.draw(player.show.frame(width: width, height: height, seconds: seconds), width: width, height: height, into: drawable.texture, with: commands) }
        catch { free.signal(); wentWrong(error); return }
        commands.present(drawable)
        commands.addCompletedHandler { [free, weak self] done in
            free.signal()
            if done.status == .error {
                let error = done.error ?? LiveRenderer.Problem.failed("")
                DispatchQueue.main.async { self?.wentWrong(error) }
                return
            }
            let time = (done.gpuEndTime - done.gpuStartTime) * 1000
            DispatchQueue.main.async { self?.measured(time, interval * 1000) }
        }
        commands.commit()
    }
    /// The graphics card can refuse a frame, for example after sleep or when memory is short. Live lets go of
    /// what it can make again, waits a little longer each time, and draws fewer pixels.
    private func wentWrong(_ error: Error) {
        let now = CACurrentMediaTime()
        if failures == 0 { failingSince = now; told = false }
        failures += 1
        if failures == 1 || failures % 20 == 0 { Self.log.error("A frame couldn’t be drawn (\(self.failures) in a row): \(error.localizedDescription, privacy: .public)") }
        renderer.recover()
        again = now + min(1, 0.05 * Double(failures))
        if failures % 3 == 0 { scale = max(0.5, scale * 0.85); calmSince = frames }
        if now - failingSince > 2, !told { told = true; failed?("The picture can’t be drawn. \(error.localizedDescription) Live keeps trying.") }
    }
    private func measured(_ time: Double, _ interval: Double) {
        if failures > 0 { Self.log.notice("Drawing again after \(self.failures) frames"); failures = 0 }
        frames += 1; drawing.append(time)
        if drawing.count > 72_000 { drawing.removeFirst(36_000) }
        recent.append(time)
        guard recent.count >= 45 else { return }
        let usual = recent.sorted()[33]; recent.removeAll(keepingCapacity: true)
        // Fewer pixels at once when it gets tight, more again only after a long quiet time.
        if usual > interval * 0.8, scale > 0.5 { scale = max(0.5, scale * 0.85); calmSince = frames }
        else if usual < interval * 0.4, scale < 1, frames - calmSince > 1800 { scale = min(1, scale / 0.85); calmSince = frames }
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let trackingArea { removeTrackingArea(trackingArea) }
        let area = NSTrackingArea(rect: .zero, options: [.mouseMoved, .activeInKeyWindow, .inVisibleRect], owner: self); addTrackingArea(area); trackingArea = area
    }
    override func mouseMoved(with event: NSEvent) { if abs(event.deltaX) + abs(event.deltaY) > 0 { moved?() } }
    override func mouseDown(with event: NSEvent) { if event.clickCount == 2 { window?.toggleFullScreen(nil) } else { moved?() } }
}

/// What the bar shows. It only changes when something does, because it is asked for every frame.
@MainActor @Observable
final class LiveControls {
    enum Action { case cue(LiveCue), listen(LiveSession.Sound), chooseMusic, save, end }
    private(set) var shown = false
    private(set) var held = false
    private(set) var black = false
    private(set) var wild = 0.4
    private(set) var sound = LiveSession.Sound.off
    private(set) var listening = false
    /// It comes and goes by itself, without the bar.
    private(set) var message: String?
    @ObservationIgnored private var silencing: DispatchWorkItem?
    @ObservationIgnored var act: ((Action) -> Void)?
    @ObservationIgnored var changed: ((Bool) -> Void)?
    @ObservationIgnored var pinned = false { didSet { if oldValue, !pinned { wake() } } }
    @ObservationIgnored private var hiding: DispatchWorkItem?
    @ObservationIgnored private var menus: [NSObjectProtocol] = []

    init() {
        let center = NotificationCenter.default
        menus = [center.addObserver(forName: NSMenu.didBeginTrackingNotification, object: nil, queue: .main) { [weak self] _ in MainActor.assumeIsolated { self?.pinned = true } },
                 center.addObserver(forName: NSMenu.didEndTrackingNotification, object: nil, queue: .main) { [weak self] _ in MainActor.assumeIsolated { self?.pinned = false } }]
    }
    deinit { menus.forEach(NotificationCenter.default.removeObserver) }

    /// Shows the bar for a moment, or for as long as it is used.
    func wake(_ seconds: Double = 2.5) {
        if !shown { shown = true; changed?(true) }
        hiding?.cancel()
        let work = DispatchWorkItem { [weak self] in self?.hide() }
        hiding = work; DispatchQueue.main.asyncAfter(deadline: .now() + seconds, execute: work)
    }
    private func hide() {
        // VoiceOver needs the bar to stay.
        guard !pinned, !NSWorkspace.shared.isVoiceOverEnabled else { wake(); return }
        shown = false; changed?(false)
    }
    func say(_ text: String, seconds: Double = 8) {
        message = text; silencing?.cancel()
        let work = DispatchWorkItem { [weak self] in self?.message = nil }
        silencing = work; DispatchQueue.main.asyncAfter(deadline: .now() + seconds, execute: work)
    }
    func update(held: Bool, black: Bool, wild: Double, sound: LiveSession.Sound, listening: Bool) {
        if self.held != held { self.held = held }
        if self.black != black { self.black = black }
        if self.wild != wild { self.wild = wild }
        if self.sound != sound { self.sound = sound }
        if self.listening != listening { self.listening = listening }
    }
}

/// The controls at the lower edge. They are there only while the pointer moves. A message is there for a
/// few seconds.
struct LiveBar: View {
    let controls: LiveControls
    var body: some View {
        VStack(spacing: 10) {
            if let message = controls.message {
                Text(message).font(.callout).multilineTextAlignment(.center).frame(width: 380).fixedSize(horizontal: false, vertical: true).padding(.horizontal, 16).padding(.vertical, 8)
                    .modifier(LiveGlass(round: 20)).accessibilityIdentifier("live-message").transition(.opacity)
            }
            HStack(spacing: 4) {
                button("Next", "forward.end.fill", "→", "live-next") { .cue(.next) }
                button(controls.held ? "Go On" : "Hold", controls.held ? "play.fill" : "pause.fill", "Space", "live-hold") { .cue(.hold) }
                gap
                button("Calmer", "minus", "↓", "live-calmer") { .cue(.calmer) }.disabled(controls.wild <= 0.001)
                Level(value: controls.wild)
                button("Wilder", "plus", "↑", "live-wilder") { .cue(.wilder) }.disabled(controls.wild >= 0.999)
                gap
                button("Another Palette", "swatchpalette", "P", "live-palette") { .cue(.palette) }
                button(controls.black ? "Picture" : "Black", controls.black ? "circle.lefthalf.filled" : "circle.fill", "B", "live-black") { .cue(.black) }
                gap
                soundMenu
                button("Save Performance…", "square.and.arrow.down", "⌘S", "live-save") { .save }
                button("End", "xmark", "Esc", "live-end") { .end }
            }
            .padding(.horizontal, 10).padding(.vertical, 6).modifier(LiveGlass())
            .onHover { controls.pinned = $0 }
            .opacity(controls.shown ? 1 : 0).animation(.easeOut(duration: controls.shown ? 0.15 : 0.5), value: controls.shown)
            .allowsHitTesting(controls.shown).accessibilityHidden(!controls.shown)
        }
        .padding(.top, 20).padding(.horizontal, 24).padding(.bottom, 28)
        .animation(.easeOut(duration: 0.4), value: controls.message)
        .environment(\.colorScheme, .dark)
    }
    private var gap: some View { Color.clear.frame(width: 10, height: 1) }
    private func button(_ name: String, _ symbol: String, _ key: String, _ id: String, _ action: @escaping () -> LiveControls.Action) -> some View {
        Button { controls.act?(action()) } label: { Image(systemName: symbol).frame(width: 30, height: 30).contentShape(Rectangle()) }
            .buttonStyle(.borderless).focusable(false).foregroundStyle(.primary).accessibilityLabel(name).accessibilityIdentifier(id).help("\(name) (\(key))")
    }
    private var soundMenu: some View {
        Menu {
            // The choice is made by the action, because the microphone may be refused.
            Toggle("No Sound", isOn: Binding(get: { controls.sound == .off }, set: { _ in controls.act?(.listen(.off)) }))
            Toggle("Microphone", isOn: Binding(get: { controls.sound == .microphone }, set: { _ in controls.act?(.listen(.microphone)) }))
            if case .file(let url) = controls.sound { Toggle(url.deletingPathExtension().lastPathComponent, isOn: .constant(true)) }
            Divider()
            Button("Music File…") { controls.act?(.chooseMusic) }
        } label: {
            Image(systemName: controls.listening ? "waveform" : "waveform.slash").frame(width: 30, height: 30).contentShape(Rectangle())
        }
        .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize().focusable(false)
        .accessibilityLabel("Sound").accessibilityValue(controls.listening ? "on" : "off").accessibilityIdentifier("live-sound").help("What Live listens to (S turns it on and off)")
    }
    private struct Level: View {
        let value: Double
        var body: some View {
            Capsule().fill(.white.opacity(0.25)).frame(width: 64, height: 4)
                .overlay(alignment: .leading) { Capsule().fill(.white).frame(width: max(4, 64 * value), height: 4) }
                .accessibilityElement().accessibilityLabel("Wildness").accessibilityValue("\(Int((value * 100).rounded())) percent").accessibilityIdentifier("live-level")
        }
    }
}
private struct LiveGlass: ViewModifier {
    var round = 100.0
    /// The picture behind can be anything, also pure white, so there is enough black over the glass for
    /// white symbols and text to be read.
    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: round, style: .continuous), dark = content.background(.black.opacity(0.58), in: shape)
        Group {
            if #available(macOS 26.0, *) { dark.glassEffect(.regular, in: shape) } else { dark.background(.ultraThickMaterial, in: shape) }
        }
    }
}
