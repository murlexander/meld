import AppKit
import AVFoundation
import SwiftUI
import UniformTypeIdentifiers

/// One performance in a window: it draws, listens, plays music, takes keys and can be saved.
@MainActor
final class LiveSession: NSObject, NSWindowDelegate, AVAudioPlayerDelegate {
    /// What is played, as it is written in a performance file.
    struct Program {
        var settings = LiveSettings(), cues: [LiveCueAt] = [], folder: String?, photographs: [URL] = []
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
    /// The music. It started this many seconds into the performance.
    private var music: AVAudioPlayer?, musicStart = 0.0
    /// The one file that has played from `at` until now without a break, for the performance file.
    private var tape: (file: URL, at: Double)?
    private var filesPlayed = 0
    private let awake: NSObjectProtocol
    private var ended = false
    var whenEnded: ((LiveSession) -> Void)?

    /// `heard` is what an earlier performance heard. With `sound` too, the file is only played along.
    init(_ program: Program, material: (Double) -> LiveMaterial, renderer: LiveRenderer, ratio: Double, sound track: LiveSound.Track? = nil, soundStart: Double = 0, heard: [LiveHearing]? = nil, muted: Bool = false) {
        self.program = program
        awake = ProcessInfo.processInfo.beginActivity(options: [.userInitiated, .idleDisplaySleepDisabled], reason: "Meld is playing Live")
        player = LivePlayer(program.settings, material: material(ratio), cues: program.cues, input: heard.map { .record($0) } ?? .none, waits: false)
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
        if let track {
            if heard == nil { player.listen(to: .file(track, clock: nil)); self.sound = .file(track.file); lastSound = self.sound }
            load(track, at: soundStart)
            if heard == nil { player.listen(to: .file(track, clock: musicClock)) }
            if muted { player.startMuted(); tape = nil }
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
        screen.stop(); stopSound(); controls.act = nil; window.delegate = nil
        ProcessInfo.processInfo.endActivity(awake)
        NSCursor.setHiddenUntilMouseMoves(false)
        window.close()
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
            if case .file = sound, player.hasFile { player.press(.sound); tape = nil }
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
        if let music {
            let plays = player.playsRecord ? show.time >= musicStart : player.listening
            if plays != music.isPlaying { if plays { music.play() } else { music.pause() } }
        }
        if player.hopeless, let problem = player.problem { controls.say(problem.localizedDescription) }
    }

    // MARK: Sound

    private var musicClock: () -> Double { { [weak music] in music?.currentTime ?? 0 } }
    private func load(_ track: LiveSound.Track, at start: Double) {
        music = try? AVAudioPlayer(contentsOf: track.file)
        music?.numberOfLoops = -1; music?.prepareToPlay(); musicStart = start
        filesPlayed += 1; tape = filesPlayed == 1 ? (track.file, start) : nil
    }
    private func stopSound() { player.listen(to: .none); music?.stop(); music = nil; tape = nil; sound = .off }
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
                    self.stopSound(); self.player.listen(to: .microphone(microphone)); self.sound = .microphone; self.lastSound = .microphone
                } catch { self.controls.say(error.localizedDescription) }
                self.follow()
            }
        case .file(let url):
            do {
                let track = try LiveSound.Track(url)
                stopSound(); load(track, at: player.show.time)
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
        if player.heard.contains(where: { $0 != .none }) { record.sound = .init(file: tape?.file.path, at: tape?.at, heard: LivePerformance.pack(player.heard)) }
        return record
    }
    private func save() {
        let made: LivePerformance
        do { made = try record() } catch { controls.say(error.localizedDescription); return }
        let panel = NSSavePanel(), day = DateFormatter()
        day.locale = Locale(identifier: "en_US_POSIX"); day.dateFormat = "yyyy-MM-dd HH.mm"
        panel.nameFieldStringValue = "Meld Live \(day.string(from: Date())).performance.json"
        panel.message = "Saves what was played until now. “meld live” plays the file again or makes a video from it."
        panel.beginSheetModal(for: window) { [weak self] response in
            guard response == .OK, let url = panel.url else { return }
            do { try made.data().write(to: url, options: .atomic); self?.controls.say("Saved \(url.lastPathComponent)") }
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
        do { try liveSession(display: LiveSession.display).open() }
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
    func step(_ seconds: Double, interval: Double = 1 / 60) {
        owed += seconds * Double(LiveShow.rate)
        player.advance(to: player.show.tick + Int(owed)); owed -= owed.rounded(.down)
        stepped?()
        guard window?.occlusionState.contains(.visible) != false || link == nil else { return }
        draw(seconds, interval)
    }
    var shownSize: (width: Int, height: Int) { (max(128, Int(metal.drawableSize.width)), max(128, Int(metal.drawableSize.height))) }
    private func draw(_ seconds: Double, _ interval: Double) {
        let points = bounds.size, density = window?.backingScaleFactor ?? 2, full = CGSize(width: (points.width * density).rounded(), height: (points.height * density).rounded())
        guard full.width >= 16, full.height >= 16, free.wait(timeout: .now()) == .success else { return }
        if metal.drawableSize != full { metal.drawableSize = full; metal.contentsScale = density }
        guard let drawable = metal.nextDrawable(), let commands = renderer.queue.makeCommandBuffer() else { free.signal(); return }
        // Never more pixels than 4K has: a wall doesn't show them.
        let most = min(scale, 3840 / max(full.width, full.height)), width = max(16, Int(full.width * most) / 2 * 2), height = max(16, Int(full.height * most) / 2 * 2)
        do { try renderer.draw(player.show.frame(width: width, height: height, seconds: seconds), width: width, height: height, into: drawable.texture, with: commands) }
        catch { free.signal(); return }
        commands.present(drawable)
        commands.addCompletedHandler { [free, weak self] done in
            free.signal()
            let time = (done.gpuEndTime - done.gpuStartTime) * 1000
            DispatchQueue.main.async { self?.measured(time, interval * 1000) }
        }
        commands.commit()
    }
    private func measured(_ time: Double, _ interval: Double) {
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
    private(set) var message: String?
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
        shown = false; message = nil; changed?(false)
    }
    func say(_ text: String) { guard message != text else { return }; message = text; wake(8) }
    func update(held: Bool, black: Bool, wild: Double, sound: LiveSession.Sound, listening: Bool) {
        if self.held != held { self.held = held }
        if self.black != black { self.black = black }
        if self.wild != wild { self.wild = wild }
        if self.sound != sound { self.sound = sound }
        if self.listening != listening { self.listening = listening }
    }
}

/// The controls at the lower edge. They are there only while the pointer moves.
struct LiveBar: View {
    let controls: LiveControls
    var body: some View {
        VStack(spacing: 10) {
            if let message = controls.message {
                Text(message).font(.callout).multilineTextAlignment(.center).frame(width: 380).fixedSize(horizontal: false, vertical: true).padding(.horizontal, 16).padding(.vertical, 8)
                    .modifier(LiveGlass(round: 20)).accessibilityIdentifier("live-message")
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
        }
        .padding(.top, 20).padding(.horizontal, 24).padding(.bottom, 28)
        .opacity(controls.shown ? 1 : 0).animation(.easeOut(duration: controls.shown ? 0.15 : 0.5), value: controls.shown)
        .allowsHitTesting(controls.shown).accessibilityHidden(!controls.shown)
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
            Capsule().fill(.primary.opacity(0.22)).frame(width: 64, height: 4)
                .overlay(alignment: .leading) { Capsule().fill(.primary).frame(width: max(4, 64 * value), height: 4) }
                .accessibilityElement().accessibilityLabel("Wildness").accessibilityValue("\(Int((value * 100).rounded())) percent").accessibilityIdentifier("live-level")
        }
    }
}
private struct LiveGlass: ViewModifier {
    var round = 100.0
    @ViewBuilder func body(content: Content) -> some View {
        // The picture behind can be anything, so the glass is darkened enough for white symbols.
        if #available(macOS 26.0, *) { content.glassEffect(.regular.tint(.black.opacity(0.35)), in: RoundedRectangle(cornerRadius: round, style: .continuous)) }
        else { content.background(.ultraThickMaterial, in: RoundedRectangle(cornerRadius: round, style: .continuous)) }
    }
}
