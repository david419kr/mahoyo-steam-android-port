import UIKit
import Darwin

final class Player:UIViewController,UIGestureRecognizerDelegate {
    let keyboard = GameKeyboard()
    let engine:Runtime
    let canvas:Canvas
    let sound:Playback
    var scene:Row = [:]
    var cloudJob:CloudSync?
    var cloudAgain = false
    private var quitAfterSync = false
    private var cloudLaunch = true
    lazy var cloudButton = button(tr("cloud_sync_now")) { [weak self] in self?.syncCloud(manual:true) }
    var panel:UIView?
    var panelID = ""
    static var didOfferHelp = false
    static let suppressedAtLaunch = prefs.bool(forKey:"hideReaderHelp")
    var help:ReaderHelp?
    var previewing = false
    var opening = ReaderPull(), closing = ReaderPull()
    weak var panelScroll:UIScrollView?
    var closingOrigin = CGPoint.zero
    var draggingFromPanel = false
    var lastSize = CGSize.zero
    var prefersMenu = false
    var showDialoguePanel = true
    var menuKind:Viewport.Menu = .none
    var menuLanguage = ""
    var menuButtons = [String:UIButton]()
    var strips = [UIView]()
    var menuBounds = CGRect.zero
    var lastSafe = UIEdgeInsets.zero
    var display:Display { canvas.display }
    var marginStart:CGFloat = 100
    var dragStart = CGPoint.zero
    var resizeStart:CGFloat?
    var priorY:CGFloat = 0
    var remainingY:CGFloat = 0
    var controls = [UIButton]()
    var controlKey = ""
    var dialogKey = ""
    var tick:DispatchWorkItem?
    var suspended = false
    var held = false
    var zoomStart:CGFloat = 100
    var lastAck = ""
    var toast:UILabel?
    override var prefersStatusBarHidden:Bool { true }
    override var prefersHomeIndicatorAutoHidden:Bool { true }
    override var supportedInterfaceOrientations:UIInterfaceOrientationMask { .landscape }
    init(engine:Runtime,renderer:SceneRenderer) {
        self.engine = engine
        canvas = Canvas(renderer)
        sound = Playback(renderer.media)
        super.init(nibName:nil,bundle:nil)
    }
    required init?(coder:NSCoder) { fatalError() }
    override func viewDidLoad() {
        super.viewDidLoad()
        _ = Self.suppressedAtLaunch
        view.backgroundColor = .black
        canvas.frame = view.bounds
        canvas.autoresizingMask = [.flexibleWidth,.flexibleHeight]
        view.addSubview(canvas)
        cloudButton.backgroundColor = UIColor(red:0.06,green:0.12,blue:0.20,alpha:0.78)
        cloudButton.isHidden = true
        view.addSubview(cloudButton)
        sound.attach(canvas) { [weak self] type,arg in self?.command(type,arg) }
        canvas.onRenderError = { [weak self] in
            guard let self else { return }
            self.tick?.cancel()
            self.alert(tr("error"),tr("render_retry")) { [weak self] in
                self?.canvas.resumePresentation()
                self?.command()
            }
        }
        canvas.committed = { [weak self] s in self?.commit(s) }
        let tap = UITapGestureRecognizer(target:self,action:#selector(tapped))
        let two = UITapGestureRecognizer(target:self,action:#selector(toggleMenu))
        two.numberOfTouchesRequired = 2
        let hold = UILongPressGestureRecognizer(target:self,action:#selector(holding))
        hold.minimumPressDuration = 1
        let pan = UIPanGestureRecognizer(target:self,action:#selector(swipe))
        pan.maximumNumberOfTouches = 1
        let zoom = UIPinchGestureRecognizer(target:self,action:#selector(pinch))
        for recognizer in [tap,two,hold,pan,zoom] as [UIGestureRecognizer] {
            recognizer.delegate = self
            recognizer.cancelsTouchesInView = false
            canvas.addGestureRecognizer(recognizer)
        }
        tap.require(toFail:two)
        tap.require(toFail:hold)
        tap.require(toFail:pan)
        let nc = NotificationCenter.default
        nc.addObserver(self,selector:#selector(pause),name:UIApplication.willResignActiveNotification,object:nil)
        nc.addObserver(self,selector:#selector(resume),name:UIApplication.didBecomeActiveNotification,object:nil)
        command("textSpeed",String(Int(setting("textSpeed",40))))
        command("autoDelay",String(Int(setting("autoDelay",2400))))
    }
    override func viewDidAppear(_ animated:Bool) {
        super.viewDidAppear(animated)
        becomeFirstResponder()
        if cloudLaunch {
            cloudLaunch = false
            if CloudSession.enabled { syncCloud(manual:false) }
        }
    }
    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        applyLayout()
        layoutControls()
        canvas.refresh()
    }
    override func didReceiveMemoryWarning() { super.didReceiveMemoryWarning(); canvas.purge() }
    override var canBecomeFirstResponder:Bool { true }
    override func pressesBegan(_ presses:Set<UIPress>,with event:UIPressesEvent?) {
        let unused = presses.filter { press in
            guard let key = press.key else { return true }
            return !keyboard.down(key,self)
        }
        if !unused.isEmpty { super.pressesBegan(unused,with:event) }
    }
    override func pressesEnded(_ presses:Set<UIPress>,with event:UIPressesEvent?) {
        let unused = presses.filter { !keyboard.up($0.key,self) }
        if !unused.isEmpty { super.pressesEnded(unused,with:event) }
    }
    override func pressesCancelled(_ presses:Set<UIPress>,with event:UIPressesEvent?) {
        for press in presses { _ = keyboard.up(press.key,self,cancelled:true) }
        super.pressesCancelled(presses,with:event)
    }
    @objc func pause() {
        keyboard.reset()
        quitAfterSync = false
        suspended = true
        held = false
        _ = engine.send("skip","0")
        command("pause")
        sound.pause(true)
    }
    @objc func resume() {
        suspended = false
        canvas.resumePresentation()
        if panel == nil && cloudJob?.applying != true { command("resume"); sound.pause(false) }
    }
    func finishPendingQuit() {
        guard quitAfterSync else { return }
        quitAfterSync = false
        quit()
    }
    func quit() {
        guard scene.str("scene") == "title", panel == nil, !suspended,
              let windowScene = view.window?.windowScene else { return }
        if cloudJob != nil {
            quitAfterSync = true
            message(tr("save_sync_busy"))
            return
        }
        guard engine.send("backupPrepare").str("notice") == "Save backup ready." else {
            message(tr("progress_save_failed"))
            return
        }
        // UIKit can reject closing the only scene. Only a direct title-menu
        // Quit may end this standalone game; never end another active window.
        UIApplication.shared.requestSceneSessionDestruction(windowScene.session, options:nil) { [weak self, weak windowScene] _ in
            guard let self, let windowScene, self.view.window?.windowScene === windowScene,
                  self.scene.str("scene") == "title", self.panel == nil, !self.suspended,
                  self.cloudJob == nil else { return }
            guard UIApplication.shared.connectedScenes.count == 1 else {
                self.message(tr("quit_unavailable"))
                return
            }
            self.pause()
            Darwin.exit(EXIT_SUCCESS)
        }
    }
    func command(_ name:String = "",_ value:String = "") {
        tick?.cancel()
        receive(engine.send(name,value),command:name)
    }
    func receive(_ s:Row,command name:String) {
        let previous = scene.str("scene")
        scene = s
        if s.str("scene") != "title" { quitAfterSync = false }
        if previous != s.str("scene") {
            cloudButton.isHidden = s.str("scene") != "title" || !CloudSession.enabled
        }
        if name == "load" || name == "quickLoad" || name == "title" || previous != s.str("scene") {
            keyboard.clearFocus()
            canvas.hideText = false
        }
        canvas.scene = s
        applyLayout()
        canvas.refresh()
        sound.update(s)
        (panel as? HistoryPanel)?.syncReplay(s.row("historyReplay"))
        updateControls()
        if !s.str("error").isEmpty {
            if dialogKey != s.str("error") {
                dialogKey = s.str("error")
                alert(tr("error"),dialogKey) { [weak self] in self?.command("title") }
            }
            return
        }
        dialogKey = ""
        let mode = s.str("scene")
        if panel is Catalog && mode != panelID || panelID=="music" && mode=="title" {
            panel?.removeFromSuperview()
            panel = nil
            panelID = ""
        }
        if mode=="archive" || mode=="gallery" {
            if panel == nil {
                let catalog = Catalog(self,archive:mode=="archive")
                panelID = mode
                panel = catalog
                view.addSubview(catalog)
            }
            (panel as? Catalog)?.update(s.row(mode))
        }
        let notice = s.str("notice")
        if !notice.isEmpty && !["pause","resume","tick","backupPrepare","progressImport"].contains(name) {
            let translations = ["Saved":"saved_notice","Loaded":"loaded_notice","Save slot deleted.":"save_slot_deleted",
                                "No saved game was found.":"no_saved_game","Save transfer preparation failed.":"save_zip_failed",
                                "Unable to restore this history scene.":"history_rewind_failed"]
            message(translations[notice].map(tr) ?? notice)
        }
        if suspended || (panel != nil && !["music","gallery","archive"].contains(panelID)) { return }
        let delay = Int(s.num("nextTickMs"))
        guard delay > 0 else { return }
        let job = DispatchWorkItem { [weak self] in
            guard let self, !self.suspended else { return }
            self.command("tick",String(Int(ProcessInfo.processInfo.systemUptime*1000)))
        }
        tick = job
        DispatchQueue.main.asyncAfter(deadline:.now() + .milliseconds(delay),execute:job)
    }
    func commit(_ s:Row) {
        guard !suspended, panel == nil, s.str("error").isEmpty else { lastAck = ""; return }
        offerHelp(s)
        let v = s.str("version"), region = s.row("inputRegion")
        var type = "", arg = ""
        if s.str("waiting") == "transitionReady" {
            type = "transitionReady"
            arg = s.str("alphaRulePrepareAck",s.row("transition").str("id"))
        } else if region.flag("readyPending") || region.str("jumpRelease","0") != "0" {
            let release = region.str("jumpRelease","0") != "0"
            type = release ? "inputJumpReleased" : "inputUiReady"
            let token = region.str(release ? "jumpRelease" : "request")
            arg = [region.str("generation"),token,v,String(Int(canvas.bounds.width)),String(Int(canvas.bounds.height))].joined(separator:" ")
        } else if s.str("waiting") == "end" { type = "title" }
        else {
            let pending = ["fallNote","focusLine"].map { key -> String in
                let data = s.row("particles").row(key)
                return data.flag("pendingResource") ? data.str("revision","0") : "0"
            }
            if pending.contains(where:{$0 != "0"}) { type = "particlesReady"; arg = ([v]+pending).joined(separator:" ") }
        }
        if type.isEmpty { lastAck = ""; return }
        let key = type+arg+v
        guard lastAck != key else { return }
        lastAck = key
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            guard self.scene.str("version")==v, self.panel == nil, !self.suspended else {
                if self.lastAck == key { self.lastAck = "" }
                return
            }
            self.command(type,arg)
        }
    }
    func pointer(_ down:Bool,_ location:CGPoint) {
        let r = scene.row("inputRegion")
        if r.flag("enabled") && !r.flag("readyPending") {
            let bits = [r.str("generation"),r.str("trigger"),r.str("epoch"),down ? "1":"0",canvas.viewport.content.contains(location) ? "1":"0"]
            command("inputPointer",bits.joined(separator:" "))
        }
    }
    override func touchesBegan(_ touches:Set<UITouch>,with event:UIEvent?) {
        if let t = touches.first { pointer(true,t.location(in:canvas)) }
    }
    override func touchesEnded(_ touches:Set<UITouch>,with event:UIEvent?) {
        if let t = touches.first { pointer(false,t.location(in:canvas)) }
    }
    override func touchesCancelled(_ touches:Set<UITouch>,with event:UIEvent?) {
        if let t = touches.first { pointer(false,t.location(in:canvas)) }
    }
    @objc func tapped(_ tap:UITapGestureRecognizer) {
        guard canvas.viewport.content.contains(tap.location(in:canvas)) else { return }
        if canvas.hideText { canvas.hideText = false; applyLayout(); canvas.refresh(); return }
        let p = canvas.designPoint(tap.location(in:canvas))
        if scene.str("scene") == "title" {
            guard let a = scene.rows("actions").first(where:{$0.rect.contains(p)}) else { return }
            titleAction(a.str("id"))
        } else if !scene.row("movie").isEmpty { command("movieSkip",scene.row("movie").str("id")) }
        else if scene.row("inputRegion").flag("active") == false && controls.isEmpty { command("advance") }
    }
    func titleAction(_ id:String) {
        keyboard.clearFocus()
        switch id {
        case "exit": quit()
        case "extra": extras()
        case "settings": settings()
        case "load": slots(false)
        default: command("action",id)
        }
    }
    @objc func holding(_ gesture:UILongPressGestureRecognizer) {
        if gesture.state == .began && scene.str("scene")=="play" && !canvas.hideText && canvas.viewport.content.contains(gesture.location(in:canvas)) && controls.isEmpty {
            held = true
            command("skip","1")
        } else if held && [.ended,.cancelled,.failed].contains(gesture.state) {
            held = false
            command("skip","0")
        }
    }
    func reloadDisplay() {
        let next = Display()
        if display.dialogue != next.dialogue { showDialoguePanel = true }
        canvas.display = next
        applyLayout()
        canvas.refresh()
    }
    @objc func pinch(_ g:UIPinchGestureRecognizer) {
        guard !canvas.hideText, scene.str("scene") == "play", scene.row("movie").isEmpty else { return }
        if g.state == .began { zoomStart = display.font; marginStart = display.margin }
        let font = min(150,max(75,zoomStart*g.scale)).rounded()
        let margin = min(160,max(0,marginStart+100*(1-font/zoomStart))).rounded()
        canvas.display.font = font
        canvas.display.margin = margin
        if g.state == .ended || g.state == .cancelled {
            prefs.set(font,forKey:"fontPercent")
            prefs.set(margin,forKey:"marginPercent")
        }
        canvas.refresh()
    }
    @objc func swipe(_ g:UIPanGestureRecognizer) {
        // A refused save preview has no panel to finish, but still owns this swipe.
        defer {
            if [.ended,.cancelled,.failed].contains(g.state) { opening = ReaderPull() }
        }
        if g.state != .began && opening.page != nil {
            dragReader(g,delta:g.translation(in:canvas))
            return
        }
        guard scene.str("scene") == "play", !scene.row("inputRegion").flag("active"), controls.isEmpty,
              !canvas.hideText, scene.row("movie").isEmpty, scene.row("transition").isEmpty else { return }
        let d = g.translation(in:canvas)
        let vp = canvas.viewport
        if g.state == .began {
            let p = g.location(in:canvas)
            dragStart = CGPoint(x:p.x-d.x,y:p.y-d.y)
            priorY = 0; remainingY = 0
            resizeStart = !vp.panel.isEmpty && abs(dragStart.x-vp.panel.midX)<60 && abs(dragStart.y-vp.panel.minY-6)<14 ? vp.panel.height : nil
        }
        guard vp.content.contains(dragStart) else { return }
        if let start = resizeStart {
            let limit = vp.content.height/3/vp.basePanelHeight
            canvas.display.panelScale = min(max(0.6,limit),max(0.6,(start-d.y)/vp.basePanelHeight))
            applyLayout()
            canvas.refresh()
            if g.state == .ended || g.state == .cancelled {
                prefs.set(display.panelScale,forKey:"dialogueScale")
                resizeStart = nil
            }
            return
        }
        dragReader(g,delta:d)
    }

    func updateControls() {
        let choice = scene.row("choice"), modal = scene.row("modal")
        let key = [choice.str("revision"),modal.str("id"),modal.str("revision"),modal.str("phase")].joined(separator:"/")
        guard key != controlKey else { return }
        controlKey = key
        keyboard.clearFocus()
        controls.forEach { $0.removeFromSuperview() }
        controls.removeAll()
        for row in choice.rows("items")+modal.rows("actions") {
            let action = row.str("id")
            let label = action.isEmpty ? plain(row.str("label")) : tr(action)
            let b = button(label) { [weak self] in
                guard let self else { return }
                if action.isEmpty { self.command("choiceSelect",choice.str("revision")+" "+row.str("ordinal")) }
                else {
                    self.command("modalAction",modal.str("id")+" "+modal.str("revision")+" "+action)
                    if action=="save" { self.slots(true) }
                }
            }
            if let image = canvas.media.image(row.str("image")) {
                b.setBackgroundImage(image,for:.normal)
                b.setBackgroundImage(canvas.media.image(row.str("colorImage")),for:.highlighted)
                b.setTitle("",for:.normal)
                b.accessibilityLabel = label
            } else { b.backgroundColor = UIColor(white:0.08,alpha:0.86) }
            b.isEnabled = row.flag("enabled")
            controls.append(b)
            view.addSubview(b)
        }
        layoutControls()
    }
    func layoutControls() {
        let rows = scene.row("choice").rows("items")
        let frame = canvas.canvas
        let w = min(frame.width*0.75,480), h = min(54,frame.height / CGFloat(max(1,controls.count+1)))
        for (i,b) in controls.enumerated() {
            if !scene.row("modal").isEmpty {
                let vp = canvas.viewport
                let split = (controls.count+1)/2
                if vp.menu == .sides {
                    let inset = i<split ? canvas.safeAreaInsets.left:canvas.safeAreaInsets.right
                    let x = i<split ? inset:vp.content.maxX
                    let height = vp.itemHeight
                    b.frame = CGRect(x:x+2,y:vp.bounds.midY+CGFloat(i%split)*(height+vp.gap)-CGFloat(split)*(height+vp.gap)/2,width:vp.bar-inset-4,height:height)
                } else {
                    let width = vp.content.width/CGFloat(controls.count)
                    b.frame = CGRect(x:CGFloat(i)*width+2,y:vp.content.maxY,width:width-4,height:vp.bar)
                }
            } else if i<rows.count, rows[i].rect.width>0 {
                let r = rows[i].rect, scale = frame.width/1920
                b.frame = CGRect(x:frame.minX+r.minX*scale,y:frame.minY+r.minY*scale,width:r.width*scale,height:r.height*scale)
            } else {
                b.frame = CGRect(x:frame.midX-w/2,y:frame.midY+h*(CGFloat(i)-CGFloat(controls.count)/2),width:w,height:h-4)
            }
        }
    }
}
