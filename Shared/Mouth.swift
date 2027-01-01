/// Decides when an opened mouth is meant as a click. Needs it clearly wider than usual for about a third
/// of a second, so talking rarely sets it off. Measured against how this person rests, because not
/// everyone's mouth rests closed.
struct MouthClick {
    private var first: [Double] = []
    private var rest: Double?
    private var openFor = 0
    private var ready = true         // it must return to rest before it can click again

    /// Give it the gap between the lips about 15 times a second, or nil if they can't be seen.
    /// `wait` holds the pointer still, but never for long, so the pointer can't get stuck.
    mutating func see(_ gap: Double?) -> (click: Bool, wait: Bool) {
        guard let gap else { openFor = 0; return (false, false) }
        guard let usual = rest else {
            first.append(gap)
            if first.count >= 15 { rest = first.sorted()[7] }      // about a second
            return (false, false)
        }
        if gap < usual + 0.03 {
            ready = true
            rest = usual + (gap - usual) * 0.02      // follows slow changes, such as moving closer
        }
        openFor = gap > usual + 0.08 ? openFor + 1 : 0
        let click = openFor >= 5 && ready
        if click { ready = false }
        return (click, openFor > 0 && openFor < 20)
    }
}
