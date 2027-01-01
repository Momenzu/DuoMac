import SwiftUI
import AVFoundation

/// The Mac's screen, magnified around the pointer.
struct ScreenPane: View {
    @ObservedObject var app: Controller
    @ObservedObject var link: MacLink
    @ObservedObject var prefs: Prefs
    let look: Look
    let inset: Pose.Edges
    let pose: Pose.Kind
    @State private var dragged = CGSize.zero
    @State private var zoomStart: Double?
    // iOS resets these even when a touch is cut short, for example by folding the phone.
    // onEnded isn't called then, which used to leave a pinch "in progress" and block sliding.
    @GestureState private var sliding = false
    @GestureState private var pinching = false
    @GestureState private var touching = false
    @State private var touchPoint = CGPoint.zero
    @State private var held = false

    private var showing: Bool { link.hasPicture || app.demo }

    var body: some View {
        GeometryReader { proxy in
            let view = proxy.size
            let fit = Viewport.fitted(aspect: link.aspect, in: view)
            let zoom = prefs.fillScreen ? max(prefs.zoom, Viewport.fillZoom(fitted: fit, in: view)) : prefs.zoom
            let content = CGSize(width: fit.width * zoom, height: fit.height * zoom)
            let corner = Viewport.offset(view: view, content: content, pointer: app.pointer)
            ZStack(alignment: .topLeading) {
                look.back
                Group {
                    if app.demo { DemoPicture() } else { VideoSurface(layer: link.layer) }
                }
                .frame(width: fit.width, height: fit.height)
                .scaleEffect(zoom, anchor: .topLeading)
                .offset(x: corner.x, y: corner.y)
                .opacity(showing ? 1 : 0)
                if showing {
                    PointerRing(size: prefs.ring, progress: app.dwellProgress, holding: app.dragging)
                        .position(x: corner.x + app.pointer.x * content.width,
                                  y: corner.y + app.pointer.y * content.height)
                        .allowsHitTesting(false)
                } else {
                    Text(waiting)
                        .font(.system(size: 34, weight: .heavy))
                        .multilineTextAlignment(.center)
                        .frame(width: view.width, height: view.height)
                }
            }
            .frame(width: view.width, height: view.height, alignment: .topLeading)
            .clipped()
            .contentShape(Rectangle())
            .gesture(SpatialTapGesture().onEnded { tap in
                // Lifting off after a hold must not also click, or the menu would close.
                if !held { press(at: tap.location, corner: corner, content: content, right: false) }
            })
            // Remembers where the finger is, because a hold doesn't report its position.
            .simultaneousGesture(DragGesture(minimumDistance: 0)
                .updating($touching) { _, on, _ in on = true }
                .onChanged { touchPoint = $0.startLocation })
            .simultaneousGesture(LongPressGesture(minimumDuration: 0.6, maximumDistance: 12).onEnded { _ in
                guard !pinching else { return }
                held = true
                press(at: touchPoint, corner: corner, content: content, right: true)
            })
            // Slide anywhere on the picture to move the pointer, pinch to zoom.
            .simultaneousGesture(DragGesture(minimumDistance: 10)
                .updating($sliding) { _, on, _ in on = true }
                .onChanged { d in
                    guard !pinching else { dragged = d.translation; return }
                    let dx = Double(d.translation.width - dragged.width), dy = Double(d.translation.height - dragged.height)
                    dragged = d.translation
                    app.move(dx * prefs.pointerSpeed, dy * prefs.pointerSpeed)
                })
            .simultaneousGesture(MagnifyGesture()
                .updating($pinching) { _, on, _ in on = true }
                .onChanged { g in
                    let start = zoomStart ?? zoom
                    zoomStart = start
                    prefs.zoom = min(12, max(1, start * Double(g.magnification)))
                })
            .accessibilityElement()
            .accessibilityLabel(showing ? "Mac screen. \(app.caption)" : waiting)
        }
        .overlay(alignment: .top) { caption }
        .onChange(of: touching) { _, on in if on { held = false } }
        .onChange(of: sliding) { _, on in if !on { dragged = .zero } }
        .onChange(of: pinching) { _, on in if !on { zoomStart = nil } }
        .onChange(of: pose) { dragged = .zero; zoomStart = nil }
    }

    private var waiting: String {
        switch link.phase {
        case .connected: return "Waiting for the picture"
        case .taken: return "Your Mac is in use on another device. Tap to use it here"
        default: return "Connecting to your Mac"
        }
    }

    private func press(at p: CGPoint, corner: CGPoint, content: CGSize, right: Bool) {
        if link.phase == .taken, !app.demo { link.connect(); return }
        guard showing, content.width > 0, content.height > 0 else { return }
        let x = (p.x - corner.x) / content.width, y = (p.y - corner.y) / content.height
        if (0...1).contains(x), (0...1).contains(y) { app.point(at: CGPoint(x: x, y: y), click: true, right: right) }
    }

    private var caption: some View {
        Text(app.caption)
            .font(.system(size: 26, weight: .bold))
            .lineLimit(1).minimumScaleFactor(0.7).truncationMode(.tail)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.vertical, 6)
            .padding(.leading, max(14, inset.left)).padding(.trailing, max(14, inset.right))
            .padding(.top, inset.top)
            .background(look.back.opacity(0.85))
            .allowsHitTesting(false)
    }
}

/// Stands in for the Mac when checking the layouts in the simulator.
private struct DemoPicture: View {
    var body: some View {
        Canvas { c, size in
            c.fill(Path(CGRect(origin: .zero, size: size)), with: .color(.blue))
            for x in 0..<16 {
                for y in 0..<10 where (x + y) % 2 == 0 {
                    c.fill(Path(CGRect(x: size.width * Double(x) / 16, y: size.height * Double(y) / 10,
                                       width: size.width / 16, height: size.height / 10)), with: .color(.teal))
                }
            }
        }
    }
}

/// Black and yellow together stay visible over light and dark windows alike.
private struct PointerRing: View {
    let size: Double
    let progress: Double
    let holding: Bool

    var body: some View {
        ZStack {
            Circle().stroke(.black, lineWidth: 14)
            Circle().stroke(holding ? .red : .yellow, lineWidth: 7)
            Circle().trim(from: 0, to: progress).stroke(.green, lineWidth: 14).rotationEffect(.degrees(-90))
        }
        .frame(width: size, height: size)
    }
}

private struct VideoSurface: UIViewRepresentable {
    let layer: AVSampleBufferDisplayLayer

    final class Surface: UIView {
        var video: CALayer?
        override func layoutSubviews() {
            super.layoutSubviews()
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            video?.frame = bounds
            CATransaction.commit()
        }
    }

    func makeUIView(context: Context) -> Surface {
        let v = Surface()
        v.isUserInteractionEnabled = false
        v.video = layer
        v.layer.addSublayer(layer)
        return v
    }

    func updateUIView(_ v: Surface, context: Context) {}
}
