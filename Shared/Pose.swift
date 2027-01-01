import Foundation

/// Where the Mac's screen and the controls go, for each way of holding the Duo.
struct Pose: Equatable {
    /// Space iOS reserves at each edge, for cameras, rounded corners and the home bar.
    struct Edges: Equatable {
        var top = 0.0, left = 0.0, bottom = 0.0, right = 0.0
    }

    /// Which side the buttons go on, for people who use one hand.
    enum Hand: Int { case both, left, right }

    enum Kind { case laptop, book, open, openWithControls, closed, closedWithControls }

    var kind: Kind
    var screen: CGRect
    var controls: CGRect?
    /// A slim strip of large buttons, used when the Mac fills the display.
    var bar: CGRect?
    /// How far text over the picture must stay from its edges. The picture itself runs edge to edge.
    var textInset = Edges()

    /// `fold` is the crease, present only while the phone is partly folded.
    static func layout(size: CGSize, edges: Edges, fold: CGRect?, openControls: Bool, closedControls: Bool,
                       hand: Hand = .both) -> Pose {
        var p = arrange(size: size, edges: edges, fold: fold, openControls: openControls,
                        closedControls: closedControls, hand: hand)
        let safe = CGRect(x: edges.left, y: edges.top,
                          width: max(0, Double(size.width) - edges.left - edges.right),
                          height: max(0, Double(size.height) - edges.top - edges.bottom))
        // Buttons stay in the safe area. The picture uses every pixel.
        func fit(_ r: CGRect) -> CGRect {
            // The side margin is there for a camera at the top. Lower down, only the rounded corners matter.
            guard Double(r.minY) > Double(size.height) * 0.3 else { return r.intersection(safe) }
            let left = min(edges.left, 18), right = min(edges.right, 18)
            return r.intersection(CGRect(x: left, y: edges.top, width: max(0, Double(size.width) - left - right),
                                         height: Double(safe.height)))
        }
        p.controls = p.controls.map(fit)
        p.bar = p.bar.map(fit)
        p.textInset = Edges(top: max(0, Double(safe.minY - p.screen.minY)), left: max(0, Double(safe.minX - p.screen.minX)),
                            bottom: max(0, Double(p.screen.maxY - safe.maxY)), right: max(0, Double(p.screen.maxX - safe.maxX)))
        return p
    }

    /// An iPad using its whole screen: room for larger buttons.
    static func roomy(_ size: CGSize) -> Bool { min(size.width, size.height) >= 700 }

    private static func arrange(size: CGSize, edges: Edges, fold: CGRect?, openControls: Bool, closedControls: Bool,
                                hand: Hand) -> Pose {
        let w = Double(size.width), h = Double(size.height)

        if let fold, fold.minX >= 0, fold.minY >= 0, Double(fold.maxX) <= w + 1, Double(fold.maxY) <= h + 1 {
            if fold.height > fold.width {
                let first = CGRect(x: 0, y: 0, width: Double(fold.minX), height: h)
                let second = CGRect(x: Double(fold.maxX), y: 0, width: max(0, w - Double(fold.maxX)), height: h)
                if hand == .left { return Pose(kind: .book, screen: second, controls: first) }
                return Pose(kind: .book,
                            screen: first, controls: second)
            }
            return Pose(kind: .laptop,
                        screen: CGRect(x: 0, y: 0, width: w, height: Double(fold.minY)),
                        controls: CGRect(x: 0, y: Double(fold.maxY), width: w, height: max(0, h - Double(fold.maxY))))
        }

        let inner = min(w, h) >= 520
        let wide = w > h
        // Buttons go by the hand that uses them. Otherwise away from the camera, so its margin isn't wasted.
        let onLeft = hand == .left || (hand == .both && edges.right > edges.left + 10)
        if inner ? openControls : closedControls {
            let kind: Kind = inner ? .openWithControls : .closedWithControls
            // Closed and sideways is too short to stack. One-handed, everything stays within reach of one side.
            if wide && (!inner || hand != .both) {
                if onLeft {
                    let split = (w * 0.55).rounded()
                    return Pose(kind: kind, screen: CGRect(x: split, y: 0, width: w - split, height: h),
                                controls: CGRect(x: 0, y: 0, width: split, height: h))
                }
                let left = (w * 0.45).rounded()
                return Pose(kind: kind, screen: CGRect(x: 0, y: 0, width: left, height: h),
                            controls: CGRect(x: left, y: 0, width: w - left, height: h))
            }
            let top = (h * (!inner ? 0.42 : wide ? 0.46 : 0.52)).rounded()
            return Pose(kind: kind, screen: CGRect(x: 0, y: 0, width: w, height: top),
                        controls: CGRect(x: 0, y: top, width: w, height: h - top))
        }

        let kind: Kind = inner ? .open : .closed
        let strip = (roomy(size) ? 210.0 : 142.0) + (!wide ? edges.bottom : onLeft ? edges.left : edges.right)
        if wide && onLeft {
            return Pose(kind: kind, screen: CGRect(x: strip, y: 0, width: w - strip, height: h),
                        bar: CGRect(x: 0, y: 0, width: strip, height: h))
        }
        if wide {
            return Pose(kind: kind, screen: CGRect(x: 0, y: 0, width: w - strip, height: h),
                        bar: CGRect(x: w - strip, y: 0, width: strip, height: h))
        }
        return Pose(kind: kind, screen: CGRect(x: 0, y: 0, width: w, height: h - strip),
                    bar: CGRect(x: 0, y: h - strip, width: w, height: strip))
    }
}
