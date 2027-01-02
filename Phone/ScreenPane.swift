import SwiftUI
import AVFoundation

/// The Mac's screen, magnified around the pointer.
struct ScreenPane: View {
    @ObservedObject var app: Controller
    @ObservedObject var cursor: Cursor
    @ObservedObject var link: MacLink
    @ObservedObject var prefs: Prefs
    let look: Look
    let inset: Pose.Edges
    let pose: Pose.Kind
    /// How far the finger had slid at the last update. Nil until a slide begins.
    @State private var dragged: CGSize?
    @State private var zoomStart: Double?
    // iOS resets these even when a touch is cut short, for example by folding the phone.
    // onEnded isn't called then, which used to leave a pinch "in progress" and block sliding.
    @GestureState private var sliding = false
    @GestureState private var pinching = false
    @GestureState private var touching = false
    @State private var touchPoint = CGPoint.zero
    @State private var held = false
    @State private var touchStart = Date()

    private var showing: Bool { link.hasPicture || app.demo }

    var body: some View {
        GeometryReader { proxy in
            let view = proxy.size
            let fit = Viewport.fitted(aspect: link.aspect, in: view)
            let wanted = cursor.zoom ?? prefs.zoom
            let zoom = prefs.fillScreen ? max(wanted, Viewport.fillZoom(fitted: fit, in: view)) : wanted
            let content = CGSize(width: fit.width * zoom, height: fit.height * zoom)
            let corner = Viewport.offset(view: view, content: content, pointer: cursor.point)
            ZStack(alignment: .topLeading) {
                look.back
                VideoSurface(layer: link.layer)
                    .onAppear { if app.demo { link.showDemo() } }
                .frame(width: fit.width, height: fit.height)
                .scaleEffect(zoom, anchor: .topLeading)
                .offset(x: corner.x, y: corner.y)
                .opacity(showing ? 1 : 0)
                // Over the visible part only, which is much less work than shading the whole magnified picture.
                if prefs.gentle, showing { shade }
                if showing {
                    PointerRing(size: prefs.ring, progress: cursor.dwell, holding: app.dragging,
                                soft: prefs.gentle ? look.ink : nil)
                        .position(x: corner.x + cursor.point.x * content.width,
                                  y: corner.y + cursor.point.y * content.height)
                        .allowsHitTesting(false)
                    // On top of the ring, so it never hides one.
                    ForEach(Array(app.marks.enumerated()), id: \.offset) { i, m in
                        Text("\(i + 1)")
                            .font(.system(size: padded(26), weight: .heavy)).monospacedDigit()
                            .padding(.horizontal, 8).padding(.vertical, 2)
                            .background(look.accent, in: RoundedRectangle(cornerRadius: 8))
                            .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(.black, lineWidth: 2))
                            .foregroundStyle(look.onAccent)
                            .position(x: corner.x + m.x * content.width, y: corner.y + m.y * content.height)
                            .allowsHitTesting(false)
                    }
                } else {
                    Text(waiting)
                        .font(.system(size: padded(34), weight: .heavy))
                        .multilineTextAlignment(.center)
                        .frame(width: view.width, height: view.height)
                }
            }
            .frame(width: view.width, height: view.height, alignment: .topLeading)
            .clipped()
            .onChange(of: visible(view, corner, content), initial: true) { _, part in app.seen = part }
            .contentShape(Rectangle())
            .gesture(SpatialTapGesture().onEnded { tap in
                // Lifting off after a hold must not also click, or the menu would close.
                if !held, !prefs.steady { press(at: tap.location, corner: corner, content: content, right: false) }
            })
            // Remembers where the finger is, because a hold doesn't report its position.
            .simultaneousGesture(DragGesture(minimumDistance: 0)
                .updating($touching) { _, on, _ in on = true }
                .onChanged { touchPoint = $0.startLocation }
                .onEnded { d in
                    // A shaky tap wanders a little. Steadier touch accepts it, and uses where it began.
                    guard prefs.steady, !held, !pinching, hypot(d.translation.width, d.translation.height) < 16,
                          app.accepts("picture", timed: false) else { return }
                    press(at: d.startLocation, corner: corner, content: content, right: false)
                })
            .simultaneousGesture(LongPressGesture(minimumDuration: 0.6, maximumDistance: prefs.steady ? 16 : 12).onEnded { _ in
                guard !pinching else { return }
                held = true
                press(at: touchPoint, corner: corner, content: content, right: true)
            })
            // Slide anywhere on the picture to move the pointer, pinch to zoom.
            .simultaneousGesture(DragGesture(minimumDistance: prefs.steady ? 16 : 10)
                .updating($sliding) { _, on, _ in on = true }
                .onChanged { d in
                    guard !pinching else { dragged = d.translation; return }
                    // Counts from where the slide was noticed, so the pointer doesn't jump at the start.
                    let from = dragged ?? d.translation
                    let dx = Double(d.translation.width - from.width), dy = Double(d.translation.height - from.height)
                    dragged = d.translation
                    guard dx != 0 || dy != 0 else { return }
                    app.move(dx * prefs.pointerSpeed, dy * prefs.pointerSpeed)
                })
            .simultaneousGesture(MagnifyGesture()
                .updating($pinching) { _, on, _ in on = true }
                .onChanged { g in
                    let start = zoomStart ?? zoom
                    zoomStart = start
                    cursor.zoom = min(12, max(1, start * Double(g.magnification)))
                })
            .accessibilityElement()
            .accessibilityLabel(showing ? "Mac screen. \(app.caption)" : waiting)
        }
        .overlay(alignment: .top) {
            // Stays while dragging, because letting go is easy to forget.
            if app.captionShowing || (prefs.keepCaption && app.marks.isEmpty) || app.dragging {
                caption.transition(prefs.still ? .opacity : .move(edge: .top).combined(with: .opacity))
            }
        }
        .clipped()
        .animation(.easeInOut(duration: 0.3), value: app.captionShowing)
        .onChange(of: touching) { _, on in if on { held = false } }
        .onChange(of: sliding) { _, on in if !on { dragged = nil } }
        .onChange(of: pinching) { _, on in if !on { endPinch() } }
        .onChange(of: pose) { dragged = nil; endPinch() }
    }

    private func visible(_ view: CGSize, _ corner: CGPoint, _ content: CGSize) -> CGRect {
        guard content.width > 0, content.height > 0 else { return CGRect(x: 0, y: 0, width: 1, height: 1) }
        return CGRect(x: -corner.x / content.width, y: -corner.y / content.height,
                      width: view.width / content.width, height: view.height / content.height)
            .intersection(CGRect(x: 0, y: 0, width: 1, height: 1))
    }

    private func endPinch() {
        zoomStart = nil
        if let z = cursor.zoom { prefs.zoom = z; cursor.zoom = nil }
    }

    /// Takes the glare out of the Mac's picture. The pointer ring stays on top of it.
    @ViewBuilder private var shade: some View {
        let light = 1 - prefs.dim
        if prefs.darkMac { Color.white.blendMode(.difference).allowsHitTesting(false) }      // white becomes black
        if prefs.warm {
            // Warms and darkens in one step, because this is redrawn with every picture.
            Color(red: light, green: 0.8 * light, blue: 0.56 * light).blendMode(.multiply).allowsHitTesting(false)
        } else {
            Color.black.opacity(prefs.dim).allowsHitTesting(false)
        }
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
        if (0...1).contains(x), (0...1).contains(y) {
            let p = CGPoint(x: x, y: y)
            app.point(at: app.nearest(to: p, aspect: link.aspect) ?? p, click: true, right: right)
        }
    }

    private var caption: some View {
        Text(app.caption)
            .font(.system(size: padded(26), weight: .bold))
            .lineLimit(Int(padded(3))).minimumScaleFactor(0.7).truncationMode(.tail).fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.vertical, 6)
            .padding(.leading, max(14, inset.left)).padding(.trailing, max(14, inset.right))
            .padding(.top, inset.top)
            .background(look.back.opacity(0.85))
            .allowsHitTesting(false)
    }
}

/// Black and yellow together stay visible over light and dark windows alike.
private struct PointerRing: View {
    let size: Double
    let progress: Double
    let holding: Bool
    /// A calmer color, for light sensitivity.
    let soft: Color?

    var body: some View {
        ZStack {
            Circle().stroke(.black, lineWidth: 14)
            Circle().stroke(holding ? .red : soft ?? .yellow, lineWidth: 7)
            Circle().trim(from: 0, to: progress).stroke(soft == nil ? Color.green : Color(red: 0.25, green: 0.55, blue: 0.3), lineWidth: 14).rotationEffect(.degrees(-90))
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
