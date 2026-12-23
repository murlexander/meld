import AppKit
@MainActor enum LiveSession {
    struct Program { var settings: LiveSettings, cues: [LiveCueAt], folder: String?, photographs: [URL], recipes: [RecipeCard] }
    static func play(_ program: Program, material: @escaping (Double) -> LiveMaterial, renderer: LiveRenderer, sound: LiveSound.Track?, heard: [LiveHearing]?, muted: Bool, microphone: Bool) -> Never { fatalError() }
}
