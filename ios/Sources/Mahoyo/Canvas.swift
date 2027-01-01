import UIKit

func setting(_ key:String, _ fallback:CGFloat) -> CGFloat {
    (prefs.object(forKey:key) as? NSNumber).map { CGFloat($0.doubleValue) } ?? fallback
}
struct Display:Equatable {
    var locale = language
    var dynamic = setting("dynamic",1) != 0
    var ambient = setting("ambient",1) != 0
    var blur = setting("ambientBlurPercent",50)
    var dim = setting("ambientDimPercent",54)
    var resolution = setting("renderPercent",100)
    var dialogue = Int(setting("dialogue",2))
    var panelScale = setting("dialogueScale",1)
    var font = setting("fontPercent",100)
    var margin = setting("marginPercent",100)
    var backdrop = setting("fullscreenDimPercent",100)
}
func plain(_ raw:String) -> String {
    raw.replacingOccurrences(of:"<([^>|]+)\\|[^>]*>",with:"$1",options:.regularExpression)
        .replacingOccurrences(of:"@(?:[oirz]|a[12]|c[0-9])|</?[iI][^>]*>|<[fF][rR][^>]*>",with:"",options:.regularExpression)
}
extension UIImage {
    func part(_ a:[CGFloat]) -> UIImage {
        guard a.count == 4, let crop = cgImage?.cropping(to:CGRect(x:a[0],y:a[1],width:a[2],height:a[3])) else { return self }
        return UIImage(cgImage:crop)
    }
}

final class Canvas:UIView {
    private(set) var renderer:SceneRenderer
    var media:MediaStore { renderer.media }
    private var surface = MetalSurface()
    var scene:Row = [:]
    var committed:((Row)->Void)?
    var viewport = Viewport(bounds:.zero,menu:false,dynamic:false,dialogue:2,canDetach:false,panelScale:1)
    var canvas:CGRect { viewport.frame }
    var display = Display()
    var hideText = false
    private let dialogueView:Dialogue
    private var lastView:Viewport?
    private var lastDisplay:Display?
    private var previous:Row = [:]
    private var pending = false
    private var sequence = 0
    private var lastCompletion:TimeInterval = 0
    private var watch:DispatchWorkItem?
    private var recovering = false
    private var failures = 0
    var onRenderError:(()->Void)?
    func designPoint(_ point:CGPoint) -> CGPoint { viewport.point(point) }
    init(_ engine:SceneRenderer) {
        renderer = engine
        dialogueView = Dialogue(engine.media,engine.ornaments)
        super.init(frame:.zero)
        backgroundColor = .black
        isMultipleTouchEnabled = true
        dialogueView.isUserInteractionEnabled = false
        addSubview(dialogueView)
        attachSurface()
    }
    private func attachSurface() {
        surface.isUserInteractionEnabled = false
        surface.metal.device = renderer.device
        surface.metal.pixelFormat = .bgra8Unorm
        surface.metal.framebufferOnly = true
        surface.metal.isOpaque = true
        surface.metal.maximumDrawableCount = 3
        surface.metal.allowsNextDrawableTimeout = true
        insertSubview(surface,belowSubview:dialogueView)
    }
    // A dropped presentation must never latch the VM at transitionReady.
    // Measure time since the last completion, not the latest submitted tick.
    private func watchPresentation() {
        guard watch == nil else { return }
        let task = DispatchWorkItem { [weak self] in
            guard let self else { return }
            self.watch = nil
            guard self.pending, self.window != nil, UIApplication.shared.applicationState == .active else { return }
            if CACurrentMediaTime()-self.lastCompletion >= 2 {
                self.recoverPresentation()
            } else { self.watchPresentation() }
        }
        watch = task
        DispatchQueue.main.asyncAfter(deadline:.now()+2,execute:task)
    }
    private func recoverPresentation() {
        guard !recovering else { return }
        sequence += 1
        pending = false
        previous = [:]
        lastView = nil
        guard window != nil, UIApplication.shared.applicationState == .active else { return }
        guard failures < 2 else { failures = 3; onRenderError?(); return }
        failures += 1
        if failures == 1 && !renderer.isBusy {
            DispatchQueue.main.asyncAfter(deadline:.now()+0.05) { [weak self] in self?.refresh() }
            return
        }
        // A blocked driver call may still hold the old surface. Replace just the
        // presentation resources, keeping the running VM, audio and save state.
        recovering = true
        let store = media
        DispatchQueue.global(qos:.userInitiated).async { [weak self] in
            let fresh = try? SceneRenderer(media:store)
            DispatchQueue.main.async {
                guard let self else { return }
                self.recovering = false
                guard let fresh else { self.onRenderError?(); return }
                self.surface.removeFromSuperview()
                self.surface = MetalSurface()
                self.renderer = fresh
                self.attachSurface()
                self.refresh()
            }
        }
    }
    func resumePresentation() {
        failures = 0
        lastView = nil
        if pending { watchPresentation() }
    }
    required init?(coder:NSCoder) { fatalError() }
    override func didMoveToWindow() {
        super.didMoveToWindow()
        if window != nil { lastView = nil; refresh() }
    }
    func refresh() {
        let vp = viewport
        guard !recovering, failures <= 2, window != nil, vp.scale>0, !scene.isEmpty else { return }
        let target = vp.presentation(title:scene.str("scene")=="title").screen
        let changed = vp != lastView || display != lastDisplay || target != surface.frame
        if changed {
            let scale = (window?.screen.scale ?? 2)*display.resolution/100
            surface.frame = target
            surface.metal.drawableSize = CGSize(width:max(1,(target.width*scale).rounded()),height:max(1,(target.height*scale).rounded()))
            dialogueView.frame = bounds
            lastDisplay = display
            lastView = vp
        }
        let field = scene
        renderer.warm(field)
        let redraw = changed || previous.str("scene") != field.str("scene") ||
            (previous["layers"] as? NSArray) != (field["layers"] as? NSArray) ||
            (previous["transition"] as? NSDictionary) != (field["transition"] as? NSDictionary) ||
            (previous["particles"] as? NSDictionary) != (field["particles"] as? NSDictionary)
        previous = field
        if redraw {
            if !pending { lastCompletion = CACurrentMediaTime() }
            pending = true
            watchPresentation()
            sequence += 1
            let expected = sequence
            renderer.present(field,vp,display,surface.metal) { [weak self, weak renderer] ok in
                guard let self, renderer === self.renderer, !self.recovering else { return }
                if !ok {
                    if expected == self.sequence { self.recoverPresentation() }
                    return
                }
                self.lastCompletion = CACurrentMediaTime()
                self.failures = 0
                if expected == self.sequence { self.pending = false }
                self.showText(expected == self.sequence ? self.scene : field)
            }
        } else if !pending { showText(field) }
    }
    private func showText(_ field:Row) {
        dialogueView.present(field,viewport,display,hideText)
        committed?(field)
    }
    func thumbnail(_ ready:@escaping (UIImage)->Void) {
        // Freeze the UI overlay while the slot is paused. The GPU copy may
        // finish after the user continues, so do not read the live view then.
        let content = viewport.content, frame = viewport.area
        let scale = min(1,480/max(1,content.width,content.height))
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let size = CGSize(width:content.width*scale,height:content.height*scale)
        let raster = UIGraphicsImageRenderer(size:size,format:format)
        let text = raster.image { ctx in
            let g = ctx.cgContext
            g.scaleBy(x:scale,y:scale)
            g.translateBy(x:-content.minX,y:-content.minY)
            if !dialogueView.isHidden { dialogueView.layer.render(in:g) }
        }
        renderer.snapshot { background in
            ready(raster.image { ctx in
                let g = ctx.cgContext
                let area = CGRect(origin:.zero,size:size)
                UIColor.black.setFill()
                g.fill(area)
                background.draw(in:CGRect(x:(frame.minX-content.minX)*scale,y:(frame.minY-content.minY)*scale,
                                          width:frame.width*scale,height:frame.height*scale))
                text.draw(in:area)
            })
        }
    }
    func scroll(_ delta:CGFloat) -> CGFloat { dialogueView.scroll(delta) }
    func purge() { renderer.purge(); media.purge() }
}

private final class Dialogue:UIView {
    private let media:MediaStore
    private let shade = UIView()
    private let top = UIImageView(), bottom = UIImageView()
    private let paper = CAGradientLayer()
    private let handle = UIView()
    private let cursorImage = UIImageView()
    private var last:Row = [:]
    private var display = Display()
    private var vp = Viewport(bounds:.zero,menu:false,dynamic:false,dialogue:2,canDetach:false,panelScale:1)
    private var offset:CGFloat = 0
    private var maximum:CGFloat = 0
    private var cursorPage:Bool?
    private var row:Row = [:]
    private let ink = Ink()
    init(_ media:MediaStore,_ art:(UIImage,UIImage)?) {
        self.media = media
        super.init(frame:.zero)
        backgroundColor = .clear
        isOpaque = false
        top.image = art?.0
        bottom.image = art?.1
        shade.isUserInteractionEnabled = false
        addSubview(shade)
        paper.colors = [0x1a2435,0x080f1d,0x070e1b,0x0a1221].map {
            UIColor(red:CGFloat($0>>16)/255,green:CGFloat(($0>>8)&255)/255,blue:CGFloat($0&255)/255,alpha:0.8).cgColor
        }
        paper.locations = [0,0.18,0.65,1]
        layer.addSublayer(paper)
        for view in [top,bottom,handle,ink,cursorImage] { addSubview(view) }
        handle.layer.cornerRadius = 2
        handle.backgroundColor = UIColor(white:0.88,alpha:0.8)
        ink.cursor = { [weak self] r in self?.cursorImage.frame = r }
    }
    required init?(coder:NSCoder) { fatalError() }

    func present(_ s:Row,_ viewport:Viewport,_ config:Display,_ hidden:Bool) {
        let split = !viewport.panel.isEmpty
        let opacity = min(1,max(0,s.num("windowAlphaFixed16",65536)/65536))
        let show = !hidden && s.str("scene")=="play" && s.row("movie").isEmpty && (split || opacity>0 || !s.rows("text").isEmpty)
        if !show { isHidden = true; cursorImage.stopAnimating(); cursorPage = nil; return }
        let next = s.rows("text").first ?? [:]
        if !isHidden && vp == viewport && display == config && last.num("windowAlphaFixed16") == s.num("windowAlphaFixed16") && (next as NSDictionary).isEqual(to:row) { return }
        isHidden = false
        vp = viewport
        display = config
        last = s
        if row.str("text") != next.str("text") { offset = 0 }
        row = next
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }
        shade.frame = vp.area
        shade.backgroundColor = UIColor.black.withAlphaComponent(split ? 0:opacity*0.6*display.backdrop/100)
        paper.isHidden = !split
        paper.frame = vp.panel
        handle.isHidden = !split
        handle.frame = CGRect(x:vp.panel.midX-28,y:vp.panel.minY+6,width:56,height:4)
        let box = split ? vp.panel : !vp.dynamic && !display.ambient ? vp.frame : vp.area
        let strip = min(box.height*(split ? 0.13:0.1),box.width/20)
        top.frame = CGRect(x:box.minX,y:box.minY,width:box.width,height:strip)
        bottom.frame = CGRect(x:box.minX,y:box.maxY-strip,width:box.width,height:strip)
        top.alpha = split ? 1:opacity
        bottom.alpha = top.alpha
        if row.isEmpty { ink.isHidden = true; cursorImage.isHidden = true; return }
        ink.isHidden = false
        let page = row.flag("pageCursor")
        cursorImage.isHidden = !row.flag("cursor")
        if cursorImage.isHidden { cursorImage.stopAnimating(); cursorPage = nil }
        else if cursorPage != page {
            cursorPage = page
            if let sheet = media.image(page ? "pagebreak_a.cbg" : "linebreak_a.cbg") {
                let w:CGFloat = page ? 60:45,h:CGFloat = page ? 50:56
                cursorImage.animationImages = (0..<40).map { sheet.part([CGFloat($0%20)*w,CGFloat($0/20)*h,w,h]) }
                cursorImage.animationDuration = 2
                cursorImage.startAnimating()
            }
        }
        let fontSize:CGFloat
        let body:CGRect
        if split {
            fontSize = vp.panelFont*display.font/100
            let inset = max(20,box.width*0.12*display.margin/100)
            body = box.insetBy(dx:inset,dy:20)
        } else {
            let x = row.num("x",150), inset = x*display.margin/100
            fontSize = row.num("fontSize",40)*vp.scale*display.font/100
            body = vp.destination(CGRect(x:inset,y:row.num("y",100),width:row.num("w",1620)+2*(x-inset),height:row.num("h",850)),background:false)
        }
        guard body.width>0 && body.height>0 else { return }
        ink.alpha = row.num("alpha",1)
        cursorImage.alpha = ink.alpha
        maximum = ink.update(row, body, fontSize, offset, media, config.locale)
        offset = min(offset,maximum)
    }
    func scroll(_ delta:CGFloat) -> CGFloat {
        let was = offset
        offset = max(0,min(maximum,offset+delta))
        ink.setOffset(offset)
        return delta-(offset-was)
    }
}

private final class Ink:UIView {
    var cursor:((CGRect)->Void)?
    private var layout:GameTextLayout?
    private var font:DialogueFont?
    private weak var media:MediaStore?
    private var text = ""
    private var width:CGFloat = 0
    private var visible = 0
    private var active = 0
    private var shift:CGFloat = 0
    private var scrollOffset:CGFloat = 0
    private var page = false
    override init(frame:CGRect) {
        super.init(frame:frame)
        isOpaque = false
        contentMode = .redraw
    }
    required init?(coder:NSCoder) { fatalError() }
    func setOffset(_ value:CGFloat) {
        if scrollOffset != value { scrollOffset = value; setNeedsDisplay() }
    }
    func update(_ row:Row,_ body:CGRect,_ size:CGFloat,_ offset:CGFloat,_ media:MediaStore,_ locale:String) -> CGFloat {
        self.media = media
        let current = media.dialogueFont(locale)
        let raw = row.str("text")
        // Keep the configured wrap width but let the last glyph draw into the margin.
        frame = CGRect(origin:body.origin,size:CGSize(width:body.width+ceil(size),height:body.height))
        if font !== current || width != body.width || layout?.size != size || text != raw {
            width = body.width
            text = raw
            font = current
            layout = GameTextLayout(raw,font:current.map,size:size,width:width)
        }
        guard let layout else { return 0 }
        visible = Int(row.num("visibleCharacters",CGFloat(layout.ends.count)))
        active = Int(row.num("activeFrom"))
        page = row.flag("pageCursor")
        shift = max(0,layout.height(visible)-bounds.height)
        scrollOffset = min(shift,offset)
        setNeedsDisplay()
        return shift
    }
    override func draw(_ rect:CGRect) {
        guard let layout, let font, let media else { return }
        let dy = scrollOffset-shift
        font.draw(layout,media,visible:visible,active:active,dy:dy)
        let end = layout.end(visible)
        let w = layout.size*(page ? 1.1:0.7)
        let h = w*(page ? 50/60:56/45)
        let y = end.y+dy+layout.size-h/2
        cursor?(y >= bounds.height ? .zero : CGRect(x:frame.minX+end.x,y:frame.minY+y,width:w,height:h))
    }
}
