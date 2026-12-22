import SwiftUI
import AppKit

private typealias MessageState<Value> = SwiftUI.State<Value>

/// A command that failed, shown as an alert: what happened, then why and what to do.
struct Problem: Equatable, CustomStringConvertible {
    let title: String, message: String
    /// Choosing the folder again can solve it.
    var choosesFolder = false
    var description: String { "\(title)\n\(message)" }
}
/// What an export left behind. It stays until it is dismissed or other work begins.
struct ExportResult: Equatable {
    let text: String
    var files: [URL] = []
}

/// The centre of both toolbars: work under way, a short confirmation, or what is on screen.
struct StatusLine: View {
    let studio: Studio
    var body: some View {
        let progress = studio.progress
        HStack(spacing: 6) {
            if progress != nil { ProgressView().controlSize(.small).accessibilityHidden(true) }
            Text(progress ?? studio.confirmation ?? resting).monospacedDigit().lineLimit(1).truncationMode(.middle)
        }.font(.callout).foregroundStyle(.secondary).frame(maxWidth: 320)
            .help(studio.stage == .previews ? studio.trialMessage : "")
            .accessibilityElement(children: .combine).accessibilityIdentifier("status")
    }
    private var resting: String {
        studio.stage == .refine ? studio.activeTitle ?? "" : "\(counted(studio.trials.count, "preview")) · \(counted(studio.favouriteTrials.count, "pick"))"
    }
}

/// Results with something to do and problems with the session, on every screen. It floats over the
/// content, and takes no space while there is nothing to say.
struct MessageBar: View {
    let studio: Studio
    var body: some View {
        if studio.hasMessage {
            VStack(spacing: 8) {
                if let problem = studio.sessionProblem {
                    row(problem + (studio.trials.isEmpty ? "" : " Export your picks before closing."), id: "session-problem", warning: true)
                }
                if let note = studio.sessionNote {
                    row(note, id: "session-note", warning: true) { studio.sessionNote = nil }
                }
                if let result = studio.result {
                    row(result.text, id: "result", files: result.files) { studio.result = nil }
                }
            }.padding(.horizontal, 16)
                .accessibilityElement(children: .contain).accessibilityIdentifier("message-bar")
        }
    }
    private func row(_ text: String, id: String, warning: Bool = false, files: [URL] = [], dismiss: (() -> Void)? = nil) -> some View {
        HStack(spacing: 12) {
            if warning { Image(systemName: "exclamationmark.triangle.fill").symbolRenderingMode(.multicolor).accessibilityLabel("Problem") }
            Text(text).lineLimit(4).textSelection(.enabled).fixedSize(horizontal: false, vertical: true).accessibilityIdentifier(id)
            if !files.isEmpty {
                Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting(files) }.accessibilityIdentifier("show-in-finder")
            }
            if let dismiss {
                Button(action: dismiss) { Image(systemName: "xmark").frame(width: 24, height: 24).contentShape(Rectangle()) }
                    .buttonStyle(.plain).foregroundStyle(.secondary).help("Dismiss").accessibilityLabel("Dismiss").accessibilityIdentifier("dismiss-\(id)")
            }
        }.padding(.leading, 14).padding(.trailing, dismiss == nil ? 14 : 8).padding(.vertical, 8)
            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 12))
            .overlay { RoundedRectangle(cornerRadius: 12).strokeBorder(.separator) }
            .frame(maxWidth: 620)
    }
}

extension View {
    /// The alert for a command that failed.
    func problemAlert(_ studio: Studio) -> some View {
        alert(studio.error?.title ?? "", isPresented: Binding(get: { studio.error != nil }, set: { if !$0 { studio.error = nil } }), presenting: studio.error) { problem in
            if problem.choosesFolder {
                // After the alert has closed, so that the panel can take its place on the window.
                Button("Choose Folder…") { DispatchQueue.main.async { studio.chooseSourceFolder() } }
                Button("Cancel", role: .cancel) {}
            } else { Button("OK") {} }
        } message: { Text($0.message) }
    }
}
