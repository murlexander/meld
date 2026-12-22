import Foundation

/// Reads the photographs of restored pictures again. A saved session keeps no photographs, so a
/// restored layer waits for its own until the picture is opened, varied, copied or exported. A
/// photograph is found by its path, or by name inside the source folder, and must have the size
/// and date it was first read with.
final class PhotoReader {
    struct Problem: LocalizedError {
        let photo: SourceOrigin, text: String
        /// The file isn't where it was, so it may have been moved.
        var missing = false
        var hint: String { missing ? " If your photos were moved, choose their new folder." : "" }
        var errorDescription: String? { text }
    }
    private let folder: URL?
    private let cancelled: () -> Bool
    private let known: [SourceOrigin: SourceImage]
    private let loader = MaterialLoader()
    private let lock = NSLock()
    /// Photographs of one set are shared by many picks; 24 working copies hold about 400 MB.
    private let recent = NSCache<NSString, SourceImage>()
    private let decoding = DispatchSemaphore(value: 3)
    private lazy var candidates = folder.flatMap { try? MaterialLoader.scan($0, cancelled: cancelled).urls } ?? []

    /// `known` holds photographs that are already in memory.
    init(folder: URL?, known: [SourceOrigin: SourceImage], cancelled: @escaping () -> Bool = { false }) {
        self.folder = folder; self.known = known; self.cancelled = cancelled
        recent.countLimit = 24
    }

    /// The picture with every waiting photograph read, up to three at a time.
    func filled(_ trial: Trial) throws -> Trial {
        var trial = trial
        try trial.fill(images(trial.waiting))
        return trial
    }
    func images(_ waiting: Set<SourceOrigin>) throws -> [SourceOrigin: SourceImage] {
        let photos = Array(waiting)
        var images: [SourceOrigin: SourceImage] = [:], problem: Error?
        Concurrent.ordered(photos.count, width: 3, stop: cancelled) { i in Result { try self.image(photos[i]) } } deliver: { i, result in
            do { images[photos[i]] = try result.get() } catch { problem = problem ?? error }
        }
        if cancelled() { throw CocoaError(.userCancelled) }
        if let problem { throw problem }
        return images
    }
    private func image(_ photo: SourceOrigin) throws -> SourceImage {
        let key = "\(photo.path) \(photo.modified.timeIntervalSinceReferenceDate) \(photo.workingMaximum)" as NSString
        if let image = known[photo] ?? recent.object(forKey: key) { return image }
        decoding.wait(); defer { decoding.signal() }
        let url = try find(photo)
        let image = autoreleasepool { loader.load(url, maximum: photo.workingMaximum, cancelled: cancelled)?.layer.image }
        guard let image, let origin = image.origin, origin.development == photo.development else {
            throw Problem(photo: photo, text: "\(url.lastPathComponent) can’t be opened.")
        }
        // It may have changed while it was decoded.
        guard origin.bytes == photo.bytes, origin.modified == photo.modified else { throw changed(photo) }
        recent.setObject(image, forKey: key)
        return image
    }
    /// The file, or why it can't be used. Nothing is decoded.
    func find(_ photo: SourceOrigin) throws -> URL {
        if photo.unchanged { return URL(fileURLWithPath: photo.path) }
        let name = (photo.path as NSString).lastPathComponent
        lock.lock(); let candidates = candidates; lock.unlock()
        if let moved = candidates.first(where: { url in
            url.lastPathComponent == name && SourceOrigin.Stamp(url).map { $0.bytes == photo.bytes && $0.modified == photo.modified } == true
        }) { return moved }
        let parts = photo.path.split(separator: "/", maxSplits: 2)
        if parts.count == 3, parts[0] == "Volumes", !FileManager.default.fileExists(atPath: "/Volumes/\(parts[1])") {
            throw Problem(photo: photo, text: "\(name) is on \(parts[1]), which isn’t connected.", missing: true)
        }
        guard FileManager.default.fileExists(atPath: photo.path) else { throw Problem(photo: photo, text: "\(name) can’t be found.", missing: true) }
        throw changed(photo)
    }
    private func changed(_ photo: SourceOrigin) -> Problem {
        Problem(photo: photo, text: "\((photo.path as NSString).lastPathComponent) has changed since this picture was made.")
    }
}

extension Artwork {
    /// Photographs of a restored picture that have not been read yet.
    var waiting: Set<SourceOrigin> { Set(layers.compactMap(\.waiting)) }
    mutating func fill(_ images: [SourceOrigin: SourceImage]) {
        for i in layers.indices {
            guard let photo = layers[i].waiting, let image = images[photo] else { continue }
            layers[i].image = image; layers[i].sourcePath = image.origin?.path ?? layers[i].sourcePath; layers[i].waiting = nil
        }
    }
}
