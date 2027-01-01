import Foundation

/// The Android port uses dp for controls and a 1920×1080 design space for the game.
/// iOS points replace dp. System insets move controls, never the center of the scene.
struct Viewport: Equatable {
    enum Menu { case none, sides, bottom }
    let bounds: CGRect
    let menu: Menu
    let pairsDialogueWithMenu: Bool
    let bar: CGFloat
    let content: CGRect
    let area: CGRect
    let panel: CGRect
    let frame: CGRect
    let cover: CGRect
    let scale: CGFloat
    let dynamic: Bool
    let panelFont: CGFloat
    let basePanelHeight: CGFloat
    // Keep input and the offscreen scene in area. Only the final color pass
    // extends beyond that rectangle, into the gutters behind both side rails.
    func presentation(title:Bool) -> (screen:CGRect, source:CGRect) {
        if title && dynamic { return (bounds,bounds) }
        guard menu == .sides else { return (area,area) }
        return (CGRect(x:bounds.minX,y:area.minY,width:bounds.width,height:area.height),area)
    }
    var titleCover:CGRect {
        let factor = max(bounds.width/1920,bounds.height/1080)
        return CGRect(x:bounds.midX-960*factor,y:bounds.midY-540*factor,width:1920*factor,height:1080*factor)
    }
    var gap: CGFloat { bounds.height < 300 ? 4 : 8 }
    var itemHeight: CGFloat { max(1, min(72, floor((bounds.height - 32 - 3*gap)/4))) }

    static func defaultMenu(_ size: CGSize) -> Bool {
        let w = size.width, h = size.height
        guard w > 0, h > 0 else { return false }
        // Keep Android's initial visibility thresholds independent of the compact iOS toolbar.
        let bar: CGFloat = w > h*16/9 ? 68 : 58
        return w - 2*bar >= h*16/9 || h - bar >= w*9/16 + h*0.23
    }

    init(bounds: CGRect, menu visible: Bool, dynamic: Bool, dialogue: Int, canDetach: Bool,
         panelScale: CGFloat, sideInset: CGFloat = 0, showPanel: Bool = true) {
        self.bounds = bounds
        // Decide from the whole window. The toolbar must not change the decision
        // that caused it to appear, even when the pair is temporarily collapsed.
        pairsDialogueWithMenu = canDetach && (dialogue == 1 || dialogue == 2 && bounds.height >= 0.70*bounds.width)
        let detached = pairsDialogueWithMenu && showPanel
        if pairsDialogueWithMenu {
            menu = detached ? .bottom : .none
        } else {
            menu = !visible ? .none : bounds.width > bounds.height*16/9 ? .sides : .bottom
        }
        bar = menu == .none ? 0 : menu == .sides ? max(68, sideInset + 48) : 44
        let w = max(0, bounds.width - (menu == .sides ? 2*bar : 0))
        let h = max(0, bounds.height - (menu == .bottom ? bar : 0))
        content = CGRect(x:bounds.midX-w/2,y:bounds.minY,width:w,height:h)
        panelFont = h >= 600 ? 24 : 22
        basePanelHeight = ((h >= 600 ? 4 : 3)*1.65 + 0.25)*panelFont + 40
        let reserve = detached ? min(floor(h/3),(basePanelHeight*max(0.6,panelScale)).rounded()) : 0
        panel = CGRect(x:content.minX,y:content.maxY-reserve,width:w,height:reserve)
        area = CGRect(x:content.minX,y:content.minY,width:w,height:h-reserve)
        self.dynamic = dynamic
        let fit = min(w/1920,area.height/1080)
        scale = fit
        frame = CGRect(x:area.midX-960*fit,y:reserve>0 ? area.maxY-1080*fit : area.midY-540*fit,
                       width:1920*fit,height:1080*fit)
        let fill = max(w/1920,area.height/1080)
        cover = CGRect(x:area.midX-960*fill,y:area.midY-540*fill,width:1920*fill,height:1080*fill)
    }
    func destination(_ rect:CGRect, background:Bool) -> CGRect {
        let full = dynamic && background
        let origin = full ? cover : frame
        let ratio = origin.width/1920
        return CGRect(x:origin.minX+rect.origin.x*ratio,y:origin.minY+rect.origin.y*ratio,
                      width:rect.size.width*ratio,height:rect.size.height*ratio)
    }
    func point(_ p:CGPoint) -> CGPoint {
        CGPoint(x:(p.x-frame.minX)/scale,y:(p.y-frame.minY)/scale)
    }
}

enum AmbientSizes {
    struct Size:Equatable { let width:Int, height:Int }
    static func passes(width:Int,height:Int,strength:CGFloat) -> [Size] {
        guard strength>0, width>0, height>0 else { return [] }
        let scale = max(1,CGFloat(min(width,height))*0.0008*min(100,strength)/1.7,CGFloat(max(width,height))/512)
        let x = max(1,Int((CGFloat(width)/scale).rounded()))
        let y = max(1,Int((CGFloat(height)/scale).rounded()))
        var w = width, h = height
        var result = [Size]()
        repeat {
            w = max(x,(w+1)/2)
            h = max(y,(h+1)/2)
            result.append(Size(width:w,height:h))
        } while w>x || h>y
        result.append(Size(width:w,height:h))
        result.append(Size(width:w,height:h))
        return result
    }
}
