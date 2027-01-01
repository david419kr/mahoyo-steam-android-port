import UIKit

extension Player {
    func applyLayout() {
        let bounds = canvas.bounds
        if bounds.isEmpty { return }
        if lastSize != bounds.size {
            lastSize = bounds.size
            prefersMenu = Viewport.defaultMenu(bounds.size)
            showDialoguePanel = true
        }
        let mode = scene.str("scene")
        let extra = ["archive","gallery","music"].contains(mode)
        let tea = mode == "teatime" || scene.row("modal").str("kind") == "teatime"
        let restricted = scene.row("inputRegion").flag("active")
        let visible = !restricted && !extra && (tea || prefersMenu)
        let full = tea || scene.str("module").uppercased().contains("TEATIME")
        let safe = canvas.safeAreaInsets
        let vp = Viewport(bounds:bounds, menu:visible, dynamic:display.dynamic && !full,
                          dialogue:display.dialogue, canDetach:!restricted && !full && (mode=="play" || mode=="history") && scene.row("movie").isEmpty,
                          panelScale:display.panelScale,sideInset:max(safe.left,safe.right),
                          showPanel:showDialoguePanel && !canvas.hideText)
        let changed = vp != canvas.viewport
        if changed {
            canvas.viewport = vp
            layoutControls()
            cloudButton.frame = CGRect(x:max(safe.left,vp.content.minX)+12,y:safe.top+8,width:150,height:40)
        }
        sound.layout(vp.frame)
        let kind = tea ? Viewport.Menu.none : vp.menu
        if kind != menuKind || menuLanguage != display.locale {
            menuKind = kind
            menuLanguage = display.locale
            rebuildMenu()
        }
        let resized = menuBounds != bounds || lastSafe != safe
        if changed || resized {
            menuBounds = bounds
            lastSafe = safe
            arrangeMenu(vp,safe)
        }
        syncMenu(resized:resized)
    }

    @objc func toggleMenu() {
        guard panel == nil, !scene.row("inputRegion").flag("active"),
              !["archive","gallery","music","teatime"].contains(scene.str("scene")),
              scene.row("modal").isEmpty else { return }
        if canvas.viewport.pairsDialogueWithMenu {
            showDialoguePanel = canvas.viewport.panel.isEmpty
            canvas.hideText = false
        } else {
            prefersMenu.toggle()
        }
        applyLayout()
        canvas.refresh()
    }

    private func rebuildMenu() {
        strips.forEach { $0.removeFromSuperview() }
        strips.removeAll()
        menuButtons.removeAll()
        menuBounds = .zero
        guard menuKind != .none else { return }
        let rails = menuKind == .sides
        let ids = ["save","load","history","auto","skip","hide","title","settings"]
        for side in 0..<(rails ? 2:1) {
            let strip = UIView()
            // Match the bottom of the detached dialogue gradient over black.
            strip.backgroundColor = rails ? UIColor(red:0.063,green:0.118,blue:0.20,alpha:0.70)
                : UIColor(red:8/255,green:14/255,blue:26/255,alpha:1)
            strip.layer.cornerRadius = rails ? 16:0
            strip.isUserInteractionEnabled = true
            strips.append(strip)
            if let panel { view.insertSubview(strip,belowSubview:panel) } else { view.addSubview(strip) }
            for i in 0..<(rails ? 4:8) {
                let key = ids[side*4+i]
                let b = UIButton(type:.custom)
                b.accessibilityIdentifier = key
                b.titleLabel?.adjustsFontSizeToFitWidth = true
                b.titleLabel?.minimumScaleFactor = 0.68
                b.addAction(UIAction { [weak self] _ in self?.menuAction(key) },for:.touchUpInside)
                strip.addSubview(b)
                menuButtons[key] = b
            }
        }
    }
    private func arrangeMenu(_ vp:Viewport,_ safe:UIEdgeInsets) {
        let rails = menuKind == .sides
        let width = vp.bounds.width
        for (index,strip) in strips.enumerated() {
            if rails {
                let x = index == 0 ? safe.left : width-vp.bar
                let available = vp.bar - (index == 0 ? safe.left : safe.right)
                strip.frame = CGRect(x:x+2,y:8,width:available-4,height:vp.bounds.height-16)
                let h = vp.itemHeight
                let start = (strip.bounds.height-4*h-3*vp.gap)/2
                for (i,b) in strip.subviews.enumerated() {
                    b.frame = CGRect(x:0,y:start+CGFloat(i)*(h+vp.gap),width:strip.bounds.width,height:h)
                }
            } else {
                strip.frame = CGRect(x:0,y:vp.content.maxY,width:width,height:vp.bar)
                let step = (width-safe.left-safe.right-8)/8
                for (i,b) in strip.subviews.enumerated() {
                    b.frame = CGRect(x:safe.left+4+CGFloat(i)*step,y:0,width:step,height:vp.bar)
                }
            }
        }
    }
    private func syncMenu(resized:Bool = false) {
        let bottom = menuKind == .bottom
        let heldChoice = !scene.row("choice").isEmpty
        let playing = scene.str("scene")=="play"
        let movie = !scene.row("movie").isEmpty
        let icons = ["save":"square.and.arrow.down","load":"folder","history":"clock.arrow.circlepath",
                     "auto":"play.circle","skip":"forward.end","hide":"eye.slash","title":"house","settings":"gearshape"]
        for (key,b) in menuButtons {
            let active = key=="auto" ? scene.flag("automatic") : key=="skip" ? !movie && scene.flag("skipping") : key=="hide" && canvas.hideText
            let enabled = key=="save" ? playing : ["auto","history","skip"].contains(key) ? !heldChoice && (playing || movie) : true
            guard b.configuration == nil || (bottom && resized) || active != b.isSelected || enabled != b.isEnabled else { continue }
            b.isEnabled = enabled
            b.isSelected = active
            let title = tr(key=="hide" && active ? "show":key)
            let icon = active ? (key=="hide" ? "eye":"pause.fill") : icons[key]!
            var config = UIButton.Configuration.plain()
            config.title = title
            let compact = bottom && b.bounds.width < 84
            let pointSize:CGFloat = bottom ? (compact ? 12:16) : 20
            config.image = UIImage(systemName:icon,withConfiguration:UIImage.SymbolConfiguration(pointSize:pointSize,weight:.medium))
            config.imagePlacement = bottom ? .leading:.top
            config.imagePadding = compact ? 2 : bottom ? 6:5
            config.contentInsets = NSDirectionalEdgeInsets(top:2,leading:0,bottom:2,trailing:0)
            config.titleLineBreakMode = .byTruncatingTail
            config.titleTextAttributesTransformer = UIConfigurationTextAttributesTransformer { previous in
                var a = previous
                a.font = .systemFont(ofSize:bottom && !compact ? 12:11,weight:.medium)
                return a
            }
            if bottom {
                config.baseForegroundColor = active ? UIColor(white:0.92,alpha:1) : UIColor(red:0.63,green:0.69,blue:0.77,alpha:1)
                config.background.backgroundColor = active ? UIColor(red:0.10,green:0.16,blue:0.24,alpha:1) : .clear
                config.background.backgroundInsets = NSDirectionalEdgeInsets(top:4,leading:2,bottom:4,trailing:2)
                config.background.cornerRadius = 8
            } else {
                config.baseForegroundColor = active ? .white : UIColor(red:0.82,green:0.88,blue:0.96,alpha:1)
                config.background.backgroundColor = active ? UIColor(red:0.20,green:0.37,blue:0.54,alpha:1) : .clear
                config.background.cornerRadius = 12
            }
            b.configuration = config
            b.titleLabel?.numberOfLines = 1
            b.accessibilityLabel = title
            b.alpha = enabled ? 1:0.4
        }
    }

    func menuAction(_ id:String) {
        guard panel == nil else { return }
        switch id {
        case "settings": settings()
        case "hide": canvas.hideText.toggle(); applyLayout(); canvas.refresh()
        case "save","load": slots(id=="save")
        case "history": history()
        case "title": confirm(tr("return_title_question")) { [weak self] in self?.command("title") }
        case "skip" where !scene.row("movie").isEmpty: command("movieSkip",scene.row("movie").str("id"))
        default: command(id)
        }
    }
}
