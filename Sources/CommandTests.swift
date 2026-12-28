import AppKit
import ImageIO

/// The command line never overwrites, never writes among the photographs and never touches the owner's
/// session. Commands run as an agent runs them, in processes of their own with another home folder. The
/// system kills them if they touch the real session, change a photograph or ask for the microphone.
@MainActor
enum CommandTests {
    private struct Answer {
        let code: Int32, json: [String: Any]
        var error: String { json["error"] as? String ?? "" }
        func names(_ key: String) -> [String] { (json["pictures"] as? [[String: Any]] ?? []).compactMap { $0[key] as? String } }
    }

    static func run(output: URL) throws {
        let check = SelfTest.check, wait = SelfTest.wait, fm = FileManager.default
        let root = try SelfTest.folder("commands", in: output), photos = try SelfTest.photographs(7, in: root), home = root.appendingPathComponent("home", isDirectory: true)
        func path(_ name: String) -> URL { root.appendingPathComponent(name) }
        func files(_ folder: URL) throws -> [String] { try fm.contentsOfDirectory(atPath: folder.path).sorted() }
        func snapshot(_ folder: URL) throws -> [String] {
            try files(folder).map { name in
                let url = folder.appendingPathComponent(name)
                return "\(name) \(try fm.attributesOfItem(atPath: url.path)[.modificationDate]!) \(SourceHashes.sha256(url) ?? "")"
            }
        }
        func object(_ url: URL) throws -> [String: Any] { try JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any] ?? [:] }
        // An owner who has a session and has chosen other settings.
        let settings = home.appendingPathComponent("Library/Preferences"), support = home.appendingPathComponent("Library/Application Support/studio.meld.draft/Session")
        for folder in [settings, support] { try fm.createDirectory(at: folder, withIntermediateDirectories: true) }
        try Data("{\"format\":1}".utf8).write(to: support.appendingPathComponent("session.json"))
        let preferences = settings.appendingPathComponent("studio.meld.draft.plist")
        try PropertyListSerialization.data(fromPropertyList: ["source.path": "/nowhere", "export.size": 4800], format: .binary, options: 0).write(to: preferences)
        let original = try snapshot(photos), originalSession = try snapshot(support), originalSettings = try Data(contentsOf: preferences)

        // Not file-write-data: macOS asks for that when it only looks up the type of a file. The hashes
        // at the end show that no photograph was written to.
        let changes = ["create", "unlink", "xattr", "flags", "mode", "times", "owner"].map { "file-write-" + $0 }.joined(separator: " ")
        let rules = """
            (version 1)(allow default)(deny file* (subpath "\(SessionStore.standard.path)") (with send-signal SIGKILL))\
            (deny \(changes) (subpath "\(photos.path)") (with send-signal SIGKILL))\
            (deny device-microphone (with send-signal SIGKILL))\
            (deny mach-lookup (global-name "com.apple.windowserver.active") (global-name "com.apple.dock.server"))
            """
        func start(_ arguments: [String]) throws -> (process: Process, output: Pipe) {
            let process = Process(), output = Pipe()
            process.executableURL = URL(fileURLWithPath: "/usr/bin/sandbox-exec"); process.arguments = ["-p", rules, Bundle.main.executablePath!] + arguments
            process.environment = ProcessInfo.processInfo.environment.merging(["CFFIXED_USER_HOME": home.path]) { $1 }
            process.currentDirectoryURL = root; process.standardOutput = output; process.standardError = FileHandle.nullDevice
            try process.run()
            return (process, output)
        }
        func answer(_ run: (process: Process, output: Pipe)) -> Answer {
            let hang = DispatchWorkItem { kill(run.process.processIdentifier, SIGKILL) }
            DispatchQueue.global().asyncAfter(deadline: .now() + 120, execute: hang)
            let data = run.output.fileHandleForReading.readDataToEndOfFile()
            run.process.waitUntilExit(); hang.cancel()
            if run.process.terminationReason != .exit { check(false, "“\(run.process.arguments!.dropFirst(3).joined(separator: " "))” ends by itself, inside its limits") }
            return Answer(code: run.process.terminationStatus, json: (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] ?? [:])
        }
        func meld(_ arguments: String...) throws -> Answer { try answer(start(arguments)) }

        // Nothing is overwritten, and nothing is written among the photographs.
        let set = try meld("make", "photos", "--out", "set", "--count", "2", "--seed", "7")
        check(set.code == 0 && set.names("file").count == 2, "make writes the pictures it was asked for")
        let before = try snapshot(path("set"))
        try fm.createSymbolicLink(at: path("link"), withDestinationURL: photos)
        for out in ["set", "photos/new", "link/new/deeper", "PHOTOS/new", "photos"] {
            let refused = try meld("make", "photos", "--out", out)
            check(refused.code == 2 && refused.error.contains(out == "set" ? "isn’t empty" : "--out"), "--out \(out) is refused")
        }
        check(try snapshot(path("set")) == before, "a refused command changes nothing")
        // The photographs' folder is known even when all of them are in its subfolders, also from a recipe
        // that was made from another one.
        try fm.createDirectory(at: path("nest"), withIntermediateDirectories: true)
        for name in ["a", "b"] { try fm.copyItem(at: photos, to: path("nest/" + name)) }
        let nested = "nested/" + (try meld("make", "nest", "--out", "nested", "--count", "1", "--seed", "5").names("recipe").first ?? "")
        let calmer = "calmer/" + (try meld("adjust", nested, "--contrast", "90", "--out", "calmer").names("recipe").first ?? "")
        for arguments in [["vary", nested], ["adjust", nested, "--contrast", "80"], ["render", calmer]] {
            let refused = try answer(start(arguments + ["--out", "nest/new"]))
            check(try refused.code == 2 && refused.error.contains("holds the photographs") && files(path("nest")) == ["a", "b"], "\(arguments[0]) doesn't write above the photographs' own folders")
        }
        // Two commands with one new folder.
        let rivals = try ["12", "4"].map { try start(["make", "photos", "--out", "shared", "--count", $0, "--seed", $0]) }.map(answer), winner = rivals.first { $0.code == 0 }
        check(try rivals.map(\.code).sorted() == [0, 2] && files(path("shared")) == (winner!.names("file") + winner!.names("recipe") + ["contact-sheet.png", "set.json"]).sorted(),
              "of two commands with one output folder, one is refused and leaves nothing there")

        // A command that is killed.
        let run = try start(["make", "photos", "--out", "killed", "--count", "48", "--seed", "9", "--size", "preview"])
        wait { !run.process.isRunning || ((try? object(path("killed/set.json"))["pictures"] as? [Any])?.count ?? 0) >= 2 }
        check(run.process.isRunning, "the command is still running when it is killed")
        kill(run.process.processIdentifier, SIGKILL); run.process.waitUntilExit()
        let listed = try object(path("killed/set.json")), pictures = listed["pictures"] as! [[String: Any]], present = try files(path("killed")).filter { !$0.hasPrefix(".") }
        check(listed["status"] as? String == "unfinished" && Set(pictures.flatMap { [$0["file"] as! String, $0["recipe"] as! String] }).isSubset(of: present), "set.json is truthful after a kill")
        check(try present.filter { $0.hasSuffix(".png") }.allSatisfy { name in
            let data = try Data(contentsOf: path("killed/" + name))
            return data.suffix(8) == Data([0x49, 0x45, 0x4E, 0x44, 0xAE, 0x42, 0x60, 0x82]) && CGImageSourceCreateWithData(data as CFData, nil).flatMap { CGImageSourceCreateImageAtIndex($0, 0, nil) }?.dataProvider?.data != nil
        } && present.filter { $0.hasSuffix(".recipe.json") }.allSatisfy { try RecipeCard(contentsOf: path("killed/" + $0)).canReopen }, "every file that a killed command left is whole")

        // Videos.
        try fm.createDirectory(at: path("way"), withIntermediateDirectories: true); try fm.createDirectory(at: path("locked"), withIntermediateDirectories: true)
        try Data("a film".utf8).write(to: path("way/film.mp4"))
        for (target, says) in [("way/film.mp4", "already there"), ("photos/new.mp4", "never writes there")] {
            let refused = try meld("live", "photos", "--render", target)
            check(try refused.code == 2 && refused.error.contains(says) && Data(contentsOf: path("way/film.mp4")) == Data("a film".utf8), "a video at \(target) is refused")
        }
        // Something is in the way of a finished video. ProRes, because the H.264 encoder can be busy with a
        // screen recording for minutes.
        let size = ["--seconds", "20", "--size", "640x360", "--fps", "60"]
        let taken = try start(["live", "photos", "--render", "way/taken.mov"] + size), locked = try start(["live", "photos", "--render", "locked/film.mov"] + size)
        func begun(_ name: String) -> Bool { ((try? files(path(name))) ?? []).contains { $0.hasPrefix(".meld-") } }
        wait { begun("way") && begun("locked") }
        try Data("another film".utf8).write(to: path("way/taken.mov")); chmod(path("locked").path, 0o555)
        let moved = answer(taken), held = answer(locked); chmod(path("locked").path, 0o755)
        check(try moved.code == 3 && moved.json["file"] as? String == path("way/taken 2.mov").path && fm.fileExists(atPath: path("way/taken 2.mov").path) && Data(contentsOf: path("way/taken.mov")) == Data("another film".utf8),
              "a video never replaces a file that appeared meanwhile")
        let place = held.json["file"] as? String ?? ""
        check(held.code == 3 && place.contains("/.meld-") && fm.fileExists(atPath: place), "a video that can’t be moved is kept, and the answer says where")

        check(try snapshot(photos) == original, "the photographs are untouched")
        check(try snapshot(support) == originalSession && Data(contentsOf: preferences) == originalSettings, "the session and the preferences are untouched")
    }
}
