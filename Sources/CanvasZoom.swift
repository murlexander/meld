import SwiftUI

private typealias ZoomState<Value> = SwiftUI.State<Value>

// Like Louppe, percentages refer to image pixels per physical display pixel.
// Meld's image is its 2400-pixel export, independent of preview resolution.
enum CanvasZoomGeometry {
    static let outputEdge: CGFloat = 2400
    static let minimum: CGFloat = 0.05
    static let maximum: CGFloat = 4

    static func imageSize(ratio: CGFloat, displayScale: CGFloat) -> CGSize {
        let edge = outputEdge / max(1, displayScale)
        return ratio >= 1 ? CGSize(width: edge, height: edge / ratio)
            : CGSize(width: edge * ratio, height: edge)
    }
    static func fit(image: CGSize, viewport: CGSize) -> CGFloat {
        max(0.001, min(max(1, viewport.width - 24) / image.width,
                       max(1, viewport.height - 24) / image.height))
    }
    static func fraction(_ scale: CGFloat) -> Double {
        log(Double(min(maximum, max(minimum, scale)) / minimum)) / log(Double(maximum / minimum))
    }
    static func scale(_ fraction: Double) -> CGFloat {
        minimum * pow(maximum / minimum, min(1, max(0, fraction)))
    }
}

/// A menu command for the canvas. `count` tells two equal commands apart.
struct CanvasZoomRequest: Equatable {
    /// 1 zooms in, -1 out, and 0 fits.
    var step = 0, count = 0
}

struct ZoomCanvas<Content: View>: View {
    var ratio: CGFloat
    var tint: Color
    /// A new value returns to Fit.
    var fitWhenChanged: AnyHashable? = nil
    var request = CanvasZoomRequest()
    var resolutionChanged: (Bool) -> Void
    @ViewBuilder var content: (CGSize) -> Content
    @Environment(\.displayScale) private var displayScale
    @ZoomState private var manualScale: CGFloat?
    @ZoomState private var pinchStart: CGFloat?

    var body: some View {
        GeometryReader { geometry in
            let base = CanvasZoomGeometry.imageSize(ratio: ratio, displayScale: displayScale)
            // The canvas fills the space behind the floating zoom capsule.
            let viewport = geometry.size
            let fitted = CanvasZoomGeometry.fit(image: base, viewport: viewport)
            let scale = manualScale ?? fitted
            let size = CGSize(width: base.width * scale, height: base.height * scale)
            ScrollView([.horizontal, .vertical]) {
                content(size)
                    .frame(width: size.width, height: size.height)
                    .padding(12)
                    .frame(minWidth: viewport.width, minHeight: viewport.height)
            }
            .defaultScrollAnchor(.center)
            .frame(width: viewport.width, height: viewport.height)
            .simultaneousGesture(MagnifyGesture().onChanged { value in
                if pinchStart == nil { pinchStart = scale }
                manualScale = min(CanvasZoomGeometry.maximum,
                                  max(CanvasZoomGeometry.minimum, (pinchStart ?? scale) * value.magnification))
            }.onEnded { _ in pinchStart = nil })
            .onChange(of: request) { _, request in
                manualScale = request.step == 0 ? nil : min(CanvasZoomGeometry.maximum, max(CanvasZoomGeometry.minimum, scale * pow(1.25, CGFloat(request.step))))
            }
            .overlay(alignment: .bottom) {
                zoomControl(scale: scale)
                    .padding(.bottom, 8)
            }
        }
        .onChange(of: manualScale != nil) { _, manual in resolutionChanged(manual) }
        .onChange(of: fitWhenChanged) { _, _ in manualScale = nil; pinchStart = nil }
    }

    private func zoomControl(scale: CGFloat) -> some View {
        HStack(spacing: 8) {
            Button("Fit") { manualScale = nil }
                .buttonStyle(.borderless)
                .fontWeight(manualScale == nil ? .semibold : .regular)
                .foregroundStyle(.primary)
                .frame(width: 30, height: 24)
                .accessibilityLabel("Zoom to Fit").accessibilityIdentifier("zoom-fit")
                .accessibilityAddTraits(manualScale == nil ? .isSelected : [])
                .help("Fit the picture in the window (⌘0)")
            ResettableSlider(value: Binding(get: { CanvasZoomGeometry.fraction(scale) },
                                  set: { manualScale = CanvasZoomGeometry.scale($0) }),
                             range: 0...1, label: "Canvas zoom", identifier: "slider-zoom", reset: { manualScale = nil },
                             small: true, fill: NSColor(tint),
                             valueDescription: "\(Int((scale * 100).rounded())) percent",
                             help: "Double-click to fit. Scroll to pan. At 100%, one pixel of a 2400-pixel export fills one display pixel.")
                .frame(width: 105)
            Text("\(Int((scale * 100).rounded()))%")
                .font(.caption.monospacedDigit()).frame(width: 40, alignment: .trailing)
        }
        .controlSize(.small)
        .padding(.horizontal, 12).padding(.vertical, 6)
        .modifier(ZoomGlass())
    }
}

private struct ZoomGlass: ViewModifier {
    @ViewBuilder func body(content: Content) -> some View {
        if #available(macOS 26.0, *) {
            content.glassEffect(.regular, in: Capsule())
        } else {
            content.background(.regularMaterial, in: Capsule())
        }
    }
}
