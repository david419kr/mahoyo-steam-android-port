import UIKit

extension Player {
    func button(_ title:String, _ action:@escaping ()->Void) -> UIButton {
        let b = UIButton(type:.system)
        b.setTitle(title,for:.normal)
        b.setTitleColor(.white,for:.normal)
        b.setTitleColor(UIColor.white.withAlphaComponent(0.32),for:.disabled)
        b.titleLabel?.font = .systemFont(ofSize:16,weight:.medium)
        b.titleLabel?.adjustsFontSizeToFitWidth = true
        b.titleLabel?.minimumScaleFactor = 0.64
        b.layer.cornerRadius = 8
        b.clipsToBounds = true
        b.addAction(UIAction { _ in action() },for:.touchUpInside)
        return b
    }
    func alert(_ title:String,_ body:String,_ completion:@escaping ()->Void) {
        let a = UIAlertController(title:title,message:body,preferredStyle:.alert)
        a.addAction(UIAlertAction(title:tr("ok"),style:.default) { _ in completion() })
        present(a,animated:true)
    }
    func confirm(_ question:String,_ completion:@escaping ()->Void) {
        let a = UIAlertController(title:question,message:nil,preferredStyle:.alert)
        a.addAction(UIAlertAction(title:tr("cancel"),style:.cancel))
        a.addAction(UIAlertAction(title:tr("ok"),style:.default) { _ in completion() })
        present(a,animated:true)
    }
    func message(_ title:String) {
        toast?.removeFromSuperview()
        let l = UILabel()
        l.text = "  "+title+"  "
        l.textColor = .white
        l.backgroundColor = UIColor.black.withAlphaComponent(0.83)
        l.font = .systemFont(ofSize:15)
        l.textAlignment = .center
        l.layer.cornerRadius = 10
        l.clipsToBounds = true
        l.sizeToFit()
        l.frame.size.height = 38
        l.center = CGPoint(x:view.bounds.midX,y:view.bounds.maxY-62)
        view.addSubview(l)
        toast = l
        UIView.animate(withDuration:0.25,delay:1.7,options:[],animations:{l.alpha=0}) { _ in l.removeFromSuperview() }
    }
    func label(_ name:String,_ size:CGFloat = 16) -> UILabel {
        let l = UILabel()
        l.text = name
        l.font = .systemFont(ofSize:size,weight:size>18 ? .semibold : .regular)
        l.textColor = .white
        l.numberOfLines = 0
        return l
    }
    func line(_ stack:UIStackView,_ items:[UIView], height:CGFloat = 48, equal:Bool = true) {
        let row = UIStackView(arrangedSubviews:items)
        row.axis = .horizontal
        row.spacing = 10
        row.distribution = equal ? .fillEqually : .fill
        row.heightAnchor.constraint(greaterThanOrEqualToConstant:height).isActive = true
        stack.addArrangedSubview(row)
    }
    func open(_ id:String, _ title:String, live:Bool = false) -> UIStackView {
        keyboard.clearFocus()
        panel?.removeFromSuperview()
        panelID = id
        let overlay = UIView(frame:view.bounds)
        overlay.autoresizingMask = [.flexibleWidth,.flexibleHeight]
        overlay.backgroundColor = UIColor(red:0.025,green:0.055,blue:0.10,alpha:0.96)
        view.addSubview(overlay)
        panel = overlay
        if !live {
            tick?.cancel()
            _ = engine.send("pause")
            sound.pause(true)
        }
        let heading = label(title,22)
        let close = button(tr("close")) { [weak self] in self?.closePanel() }
        let top = UIStackView(arrangedSubviews:[heading,UIView(),close])
        let scroll = UIScrollView()
        let body = UIStackView()
        body.axis = .vertical
        body.spacing = 10
        [top,scroll,body].forEach { $0.translatesAutoresizingMaskIntoConstraints = false }
        overlay.addSubview(top)
        overlay.addSubview(scroll)
        scroll.addSubview(body)
        let safe = overlay.safeAreaLayoutGuide
        let content = scroll.contentLayoutGuide
        NSLayoutConstraint.activate([
            top.leadingAnchor.constraint(equalTo:safe.leadingAnchor,constant:24),
            top.trailingAnchor.constraint(equalTo:safe.trailingAnchor,constant:-24),
            top.topAnchor.constraint(equalTo:safe.topAnchor,constant:4),
            close.widthAnchor.constraint(greaterThanOrEqualToConstant:72),
            top.heightAnchor.constraint(equalToConstant:48),
            scroll.topAnchor.constraint(equalTo:top.bottomAnchor,constant:6),
            scroll.leadingAnchor.constraint(equalTo:top.leadingAnchor),
            scroll.trailingAnchor.constraint(equalTo:top.trailingAnchor),
            scroll.bottomAnchor.constraint(equalTo:safe.bottomAnchor,constant:-10),
            body.topAnchor.constraint(equalTo:content.topAnchor),
            body.leadingAnchor.constraint(equalTo:content.leadingAnchor),
            body.trailingAnchor.constraint(equalTo:content.trailingAnchor),
            body.bottomAnchor.constraint(equalTo:content.bottomAnchor),
            body.widthAnchor.constraint(equalTo:scroll.frameLayoutGuide.widthAnchor)])
        if ReaderPull.Page(rawValue:id) != nil {
            installClosingGesture(overlay,scroll)
        } else {
            let gesture = UISwipeGestureRecognizer(target:self,action:#selector(closePanel))
            gesture.direction = .right
            overlay.addGestureRecognizer(gesture)
        }
        return body
    }
    @objc func closePanel() {
        keyboard.clearFocus()
        let id = panelID
        if panel is Catalog {
            let token = scene.row(id).str("id")
            if id=="archive" { command("archiveBack",token) }
            else { command("galleryAction",token+" back") }
            return
        }
        panelScroll = nil
        panelID = ""
        panel?.removeFromSuperview()
        panel = nil
        if id == "history" && scene.str("scene") == "history" { command("history") }
        if id=="music" { command("musicAction",scene.row("musicRoom").str("id")+" back") }
        let modal = scene.row("modal")
        if modal.str("phase") == "saving" { command("modalAction",modal.str("id")+" "+modal.str("revision")+" save-return") }
        reloadDisplay()
        if !suspended { command("resume"); sound.pause(false) }
    }
    func settings() {
        let body = open("settings",tr("settings"))
        func select(_ title:String,_ entries:[String],_ selected:Int,change:@escaping (Int)->Void) {
            let options = UISegmentedControl(items:entries)
            options.overrideUserInterfaceStyle = .dark
            options.selectedSegmentIndex = selected
            options.addAction(UIAction { [weak options] _ in
                if let i = options?.selectedSegmentIndex, entries.indices.contains(i) { change(i) }
            },for:.valueChanged)
            body.addArrangedSubview(label(title))
            body.addArrangedSubview(options)
        }
        select(tr("language"),languageNames,languages.firstIndex(of:language) ?? 0) { [weak self] i in
            guard let self else { return }
            self.command("language",languages[i])
            if self.scene.str("language") == languages[i] {
                prefs.set(languages[i],forKey:"language")
                self.canvas.purge()
                self.reloadDisplay()
                self.settings()
            }
        }
        select(tr("display_mode"),[tr("original_ratio"),tr("dynamic")],Int(setting("dynamic",1))) { [weak self] in prefs.set($0,forKey:"dynamic"); self?.reloadDisplay() }
        select(tr("dialogue"),[tr("fullscreen_dialogue"),tr("detached_dialogue"),tr("automatic")],Int(setting("dialogue",2))) { [weak self] in prefs.set($0,forKey:"dialogue"); self?.reloadDisplay() }
        select(tr("letterbox"),[tr("black"),tr("ambient")],Int(setting("ambient",1))) { [weak self] in prefs.set($0,forKey:"ambient"); self?.reloadDisplay() }
        for (name,key,value,low,high) in [("render_resolution","renderPercent",100,50,100),
            ("ambient_blur","ambientBlurPercent",50,0,100),("ambient_dim","ambientDimPercent",54,0,100),
            ("fullscreen_backdrop","fullscreenDimPercent",100,0,100),("font_size","fontPercent",100,75,150),("horizontal_margin","marginPercent",100,0,160),
            ("text_speed","textSpeed",40,0,100),("auto_delay","autoDelay",2400,500,10000),
            ("music","music",100,0,100),("voice","voice",100,0,100),("sound_effects","sound_effects",100,0,100)] {
            let slider = UISlider()
            slider.minimumValue = Float(low)
            slider.maximumValue = Float(high)
            slider.value = Float(setting(key,CGFloat(value)))
            let title = label(tr(name))
            let number = label(String(Int(slider.value)))
            number.textAlignment = .right
            slider.addAction(UIAction { [weak self, weak slider,weak number] _ in
                guard let slider else { return }
                var v = Int(slider.value)
                if key == "textSpeed" && v<10 { v = 0 }
                number?.text = String(v)
                prefs.set(v,forKey:key)
                if key=="textSpeed" || key=="autoDelay" { self?.command(key,String(v)) }
            },for:.valueChanged)
            let apply = UIAction { [weak self] _ in self?.reloadDisplay() }
            slider.addAction(apply,for:[.touchUpInside,.touchUpOutside,.touchCancel])
            line(body,[title,slider,number])
        }
        addCloudControls(body)
        body.addArrangedSubview(label(tr("help_title"),20))
        let reset = button(tr("help_open")) { [weak self] in
            prefs.set(false,forKey:"hideReaderHelp")
            self?.message(tr("help_reset_done"))
        }
        line(body,[reset])
        for id in ["help_two_fingers","help_down","help_up","help_right","help_left","help_hold","help_pinch"] { body.addArrangedSubview(label(tr(id),15)) }
    }
    func slots(_ saving:Bool) {
        // Do not pause the VM in a transient state where every slot is disabled.
        if saving && !scene.flag("canSave") {
            message(tr("save_wait"))
            return
        }
        if let grid = panel as? SlotPanel { grid.reload(); return }
        keyboard.clearFocus()
        tick?.cancel()
        _ = engine.send("pause")
        sound.pause(true)
        panelID = saving ? "save":"load"
        let grid = SlotPanel(self,saving:saving)
        panel = grid
        view.addSubview(grid)
    }
    func selectSlot(_ slot:Int,saving:Bool) {
        guard ManualSlots.all.contains(slot), panelID == (saving ? "save":"load"), !previewing else { return }
        let file = slotsURL.appendingPathComponent("slot\(slot).whs")
        let thumb = slotsURL.appendingPathComponent("slot\(slot).jpg")
        guard saving || files.fileExists(atPath:file.path) else { return }
        let go = {
            if saving {
                self.command("save",String(slot))
                if self.scene.str("notice") == "Saved" {
                    try? files.removeItem(at:thumb)
                    let revision = (try? files.attributesOfItem(atPath:file.path))?[.systemFileNumber] as? NSNumber
                    self.canvas.thumbnail { image in
                        let current = (try? files.attributesOfItem(atPath:file.path))?[.systemFileNumber] as? NSNumber
                        guard let revision, revision == current else { return }
                        try? image.jpegData(compressionQuality:0.85)?.write(to:thumb,options:.atomic)
                    }
                }
                let saved = self.scene.str("notice") == "Saved"
                self.closePanel()
                if saved { self.syncCloud(manual:false) }
            } else { self.closePanel(); self.command("load",String(slot)) }
        }
        if files.fileExists(atPath:file.path) { self.confirm(tr(saving ? "confirm_overwrite":"confirm_load").replacingOccurrences(of:"%d",with:String(slot)),go) }
        else { go() }
    }
    @objc func deleteSlot(_ g:UILongPressGestureRecognizer) {
        guard g.state == .began, let slot = g.view?.tag, ManualSlots.all.contains(slot),
              files.fileExists(atPath:slotsURL.appendingPathComponent("slot\(slot).whs").path) else { return }
        let warning = tr("save_slot_delete_warning").replacingOccurrences(of:"%d",with:String(slot))
        confirm(warning) {
            self.confirm(tr("save_slot_delete_final_warning").replacingOccurrences(of:"%d",with:String(slot))) {
                do {
                    try files.removeItem(at:slotsURL.appendingPathComponent("slot\(slot).whs"))
                    try? files.removeItem(at:slotsURL.appendingPathComponent("slot\(slot).jpg"))
                    self.command("slotDeleted",String(slot))
                    self.slots(self.panelID=="save")
                } catch { self.message(error.localizedDescription) }
            }
        }
    }
    func historyGroups(_ rows:[Row]) -> [[Row]] {
        var groups = [[Row]]()
        for (i,r) in rows.enumerated() {
            if i==0 || r.flag("startsGroup") || rows[i-1].flag("endsGroup") || !r.flag("metadataKnown") || !rows[i-1].flag("metadataKnown") { groups.append([]) }
            groups[groups.count-1].append(r)
        }
        return groups
    }
    func history() {
        guard scene.str("scene") == "play" else { return }
        if !previewing {
            command("history")
            guard scene.str("scene")=="history" else { return }
            // The gesture preview already has the paused rows in the right position.
            if panel is HistoryPanel { return }
        }
        let source = previewing ? engine.send("historyPreview") : scene
        keyboard.clearFocus()
        tick?.cancel()
        _ = engine.send("pause")
        sound.pause(true)
        let history = HistoryPanel(self,historyGroups(source.rows("history")))
        panelID = "history"
        panel = history
        view.addSubview(history)
        history.layoutIfNeeded()
    }
    func extras() {
        let body = open("extra",tr("browse"))
        for (kind,title) in [("archive","archive"),("gallery","gallery"),("music","music_room")] {
            let b = button(tr(title)) { [weak self] in
                guard let self else { return }
                self.closePanel()
                self.command(kind+"Open")
                if kind=="music" && self.scene.str("scene")==kind { self.showMusic() }
            }
            line(body,[b])
        }
    }
    func showMusic() {
        let body = open("music",tr("music_room"),live:true)
        let data = scene.row("musicRoom")
        let token = data.str("id")+" "
        line(body,[("previous_track","previous"),("stop","stop"),("next_track","next"),("repeat","repeat")].map { name,cmd in
            button(tr(name)) { [weak self] in self?.command("musicAction",token+cmd) }
        })
        let entries = data.rows("tracks")
        var group = [UIButton]()
        for (i,item) in entries.enumerated() {
            let unlocked = item.flag("unlocked")
            let title = unlocked ? item.str("label",String(format:"%02d",i+1)) : "–"
            let b = button(title) { [weak self] in self?.command("musicAction",token+"play "+item.str("row")) }
            b.isEnabled = unlocked
            b.backgroundColor = UIColor.white.withAlphaComponent(0.08)
            if unlocked, let atlas = canvas.media.image(item.str("atlas")) {
                b.setImage(atlas.part(item.numbers("crop")).withRenderingMode(.alwaysOriginal),for:.normal)
                b.imageView?.contentMode = .scaleAspectFit
            }
            group.append(b)
            if group.count == 2 || i==entries.count-1 { line(body,group,height:50); group=[] }
        }
    }
}
