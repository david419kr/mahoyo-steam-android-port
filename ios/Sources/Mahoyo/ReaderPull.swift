import Foundation

// Same hysteresis and thresholds as ReaderGesture, MenuCloseGesture and DragIntent.
struct ReaderPull {
    enum Page:String,CaseIterable {
        case history, settings, save, load
        var horizontal:Bool { self == .save || self == .load }
        var sign:CGFloat { self == .save || self == .history ? 1 : -1 }
        func distance(_ p:CGPoint) -> CGFloat { sign * (horizontal ? p.x : p.y) }
        func offset(_ distance:CGFloat) -> CGPoint {
            horizontal ? CGPoint(x:-sign*distance,y:0) : CGPoint(x:0,y:-sign*distance)
        }
        func extent(_ size:CGSize) -> CGFloat { horizontal ? size.width : size.height }
    }
    static let peek:CGFloat = 64
    static let commit:CGFloat = 128
    private(set) var page:Page?
    private(set) var distance:CGFloat = 0
    private var extreme:CGFloat = 0
    private var forward = true
    var accepted:Bool { page != nil && distance >= Self.commit && forward }
    mutating func move(_ delta:CGPoint, closing:Page? = nil) {
        if let page {
            let amount = page.distance(delta) * (closing == nil ? 1 : -1)
            distance = max(0,amount)
            if forward {
                if amount > extreme { extreme = amount }
                else if extreme-amount >= 4 { forward = false; extreme = amount }
            } else {
                if amount < extreme { extreme = amount }
                else if amount-extreme >= 4 { forward = true; extreme = amount }
            }
            return
        }
        for candidate in Page.allCases where closing == nil || closing == candidate {
            let amount = candidate.distance(delta) * (closing == nil ? 1 : -1)
            let cross = abs(candidate.horizontal ? delta.y : delta.x)
            guard amount >= Self.peek && amount >= 1.5*cross else { continue }
            page = candidate
            extreme = amount
            distance = amount
            break
        }
    }
    func position(_ size:CGSize, closing:Bool) -> CGPoint {
        guard let page else { return .zero }
        let extent = page.extent(size)
        let reveal = max(0,distance-Self.peek+16)
        return page.offset(closing ? min(extent,distance) : max(0,extent-reveal))
    }
}
