import UIKit

// Physical HID keys keep the PC bindings usable with Korean and Japanese IMEs.
final class GameKeyboard {
    typealias Key = UIKeyboardHIDUsage
    private var pressed = Set<Key>()
    private var fast = false
    private var shift:Key?
    private var index:Int?
    private let ring = UIView()
    private let fastKeys:Set<Key> = [.keyboardLeftControl,.keyboardRightControl,.keyboardPeriod]
    private let confirm:Set<Key> = [.keyboardZ,.keyboardReturnOrEnter,.keyboardReturn,.keypadEnter,.keyboardSpacebar]

    init() {
        ring.isUserInteractionEnabled = false
        ring.layer.cornerRadius = 8
        ring.layer.borderWidth = 2
        ring.layer.borderColor = UIColor.systemTeal.cgColor
        ring.backgroundColor = UIColor.systemTeal.withAlphaComponent(0.12)
    }
    func clearFocus() {
        index = nil
        ring.removeFromSuperview()
    }
    func reset() {
        pressed.removeAll()
        fast = false
        shift = nil
        clearFocus()
    }
    func down(_ key:UIKey,_ p:Player) -> Bool {
        let k = key.keyCode
        guard !p.suspended, p.presentedViewController == nil, p.cloudJob?.applying != true,
              !key.modifierFlags.contains(.command) else { return false }
        if pressed.contains(k) { return true }
        shift = nil
        guard handle(k,key.modifierFlags,p) else { return false }
        pressed.insert(k)
        return true
    }
    func up(_ key:UIKey?,_ p:Player,cancelled:Bool=false) -> Bool {
        guard let k = key?.keyCode, pressed.remove(k) != nil else { return false }
        if fast && pressed.isDisjoint(with:fastKeys) {
            fast = false
            if !p.held && p.scene.flag("skipping") { p.command("skip","0") }
        }
        if shift == k {
            shift = nil
            if !cancelled && !p.suspended && p.panel == nil && p.presentedViewController == nil { rewind(p) }
        }
        return true
    }
    private func handle(_ k:Key,_ flags:UIKeyModifierFlags,_ p:Player) -> Bool {
        let enter = confirm.contains(k)
        let escape = k == .keyboardEscape
        let cancel = escape || k == .keyboardX
        let mode = p.scene.str("scene")
        if let help = p.help {
            if enter || cancel { help.dismissGuide() }
            return true
        }
        if let panel = p.panel {
            guard panel.isUserInteractionEnabled, !p.previewing, (panel as? HistoryPanel)?.restoring != true else { return true }
            if cancel { p.closePanel(); return true }
            if let catalog = panel as? Catalog { return catalog.key(k,confirm:enter) }
            if let slots = panel as? SlotPanel, k == .keyboardPageDown || k == .keyboardPageUp {
                slots.turn(k == .keyboardPageDown ? 1:-1)
                return true
            }
            return panelKey(k,enter,panel)
        }
        if escape || k == .keyboardM { p.toggleMenu(); return true }
        if !p.controls.isEmpty {
            return buttons(k,enter,p.controls.filter(\.isEnabled))
        }
        guard !p.scene.row("inputRegion").flag("active") else { return false }
        if flags.contains(.alternate) {
            if k == .keyboardF4 && mode=="title" { p.quit(); return true }
            if k == .keyboardReturnOrEnter {
                prefs.set(p.display.dynamic ? 0:1,forKey:"dynamic")
                p.reloadDisplay()
                return true
            }
            return false
        }
        if k == .keyboardC { p.settings(); return true }
        if k == .keyboardL { p.slots(false); return true }
        if k == .keyboardF7 && (mode=="title" || mode=="play") { p.command("quickLoad"); return true }
        if mode=="title" {
            if k == .keyboardX { p.toggleMenu(); return true }
            let actions = p.scene.rows("actions")
            guard !actions.isEmpty else { return false }
            if enter { p.titleAction(actions[index ?? 0].str("id")); return true }
            guard let step = direction(k) else { return false }
            let i = move(step,actions.count)
            ring.frame = p.canvas.viewport.destination(actions[i].rect,background:false)
            p.canvas.addSubview(ring)
            return true
        }
        guard mode=="play" else { return false }
        if enter || k == .keyboardDownArrow {
            if p.canvas.hideText { p.menuAction("hide") }
            else if !p.scene.row("movie").isEmpty { p.menuAction("skip") }
            else { p.command("advance") }
            return true
        }
        if k == .keyboardX {
            if p.canvas.hideText { p.menuAction("hide") }
            else if p.scene.flag("skipping") { p.command("skip","0") }
            else if p.scene.flag("automatic") { p.command("auto") }
            else { p.toggleMenu() }
            return true
        }
        if k == .keyboardUpArrow { p.toggleMenu(); return true }
        if k == .keyboardF { p.menuAction("skip"); return true }
        guard p.scene.row("movie").isEmpty else { return false }
        if fastKeys.contains(k) {
            if !p.scene.flag("skipping") {
                fast = true
                p.command("skip","1")
            }
            return true
        }
        switch k {
        case .keyboardLeftShift,.keyboardRightShift: shift = k
        case .keyboardComma: rewind(p)
        case .keyboardA,.keyboardRightArrow: p.menuAction("auto")
        case .keyboardR,.keyboardLeftArrow: p.menuAction("history")
        case .keyboardDeleteOrBackspace,.keyboardDeleteForward: p.menuAction("hide")
        case .keyboardS: p.menuAction("save")
        case .keyboardP: p.menuAction("title")
        case .keyboardF6:
            if p.scene.flag("canSave") { p.command("quickSave") }
            else { p.message(tr("save_wait")) }
        default: return false
        }
        return true
    }
    private func rewind(_ p:Player) {
        guard p.scene.str("scene")=="play", p.controls.isEmpty, p.scene.row("movie").isEmpty,
              !p.scene.row("inputRegion").flag("active"), p.cloudJob?.applying != true else { return }
        let groups = p.historyGroups(p.engine.send("historyPreview").rows("history"))
        guard let prior = groups.dropLast().last,let first = prior.first,first.flag("rewindAvailable") else {
            p.history()
            return
        }
        p.command("history")
        guard p.scene.str("scene")=="history" else { return }
        p.command("historyRewind",p.scene.str("historyRevision")+" "+first.str("index")+" "+String(prior.count))
        if p.scene.str("scene")=="history" { p.command("history") }
    }
    private func direction(_ k:Key) -> Int? {
        switch k {
        case .keyboardUpArrow,.keyboardLeftArrow: return -1
        case .keyboardDownArrow,.keyboardRightArrow: return 1
        default: return nil
        }
    }
    private func move(_ step:Int,_ count:Int) -> Int {
        let i = ((index ?? (step>0 ? -1:0))+step+count)%count
        index = i
        return i
    }
    private func mark(_ control:UIControl) {
        ring.frame = control.bounds
        control.addSubview(ring)
        var parent = control.superview
        while let view = parent {
            if let scroll = view as? UIScrollView {
                scroll.scrollRectToVisible(control.convert(control.bounds,to:scroll),animated:true)
                break
            }
            parent = view.superview
        }
    }
    private func buttons(_ k:Key,_ enter:Bool,_ items:[UIButton]) -> Bool {
        guard !items.isEmpty else { return true }
        if enter {
            let item = items[min(index ?? 0,items.count-1)]
            clearFocus()
            item.sendActions(for:.touchUpInside)
        } else if let step = direction(k) { mark(items[move(step,items.count)]) }
        else { return false }
        return true
    }
    private func panelKey(_ k:Key,_ enter:Bool,_ panel:UIView) -> Bool {
        let scroll = panel.subviews.compactMap { $0 as? UIScrollView }.first
        if k == .keyboardPageDown || k == .keyboardPageUp, let scroll {
            let dy = scroll.bounds.height*0.9*(k == .keyboardPageDown ? 1 : -1)
            scroll.setContentOffset(CGPoint(x:0,y:max(0,min(scroll.contentSize.height-scroll.bounds.height,scroll.contentOffset.y+dy))),animated:true)
            clearFocus()
            return true
        }
        func collect(_ view:UIView) -> [UIControl] {
            if view.isHidden || !view.isUserInteractionEnabled { return [] }
            if let c = view as? UIControl { return c.isEnabled ? [c]:[] }
            return view.subviews.flatMap(collect)
        }
        guard let scroll else { return false }
        let list = collect(scroll)
        guard !list.isEmpty else { return true }
        if let index,list.indices.contains(index) {
            let c = list[index]
            let side = k == .keyboardLeftArrow || k == .keyboardRightArrow
            let step = k == .keyboardLeftArrow ? -1:1
            if let s = c as? UISlider,side {
                s.value += Float(step)*max(1,(s.maximumValue-s.minimumValue)/30)
                s.sendActions(for:.valueChanged)
                s.sendActions(for:.touchUpInside)
                return true
            }
            if let s = c as? UISegmentedControl,side || enter {
                s.selectedSegmentIndex = (s.selectedSegmentIndex+step+s.numberOfSegments)%s.numberOfSegments
                s.sendActions(for:.valueChanged)
                return true
            }
            if enter {
                if let s = c as? UISwitch { s.isOn.toggle(); s.sendActions(for:.valueChanged) }
                else { c.sendActions(for:.touchUpInside) }
                return true
            }
        }
        guard let step = direction(k) ?? (enter ? 1:nil) else { return false }
        mark(list[move(step,list.count)])
        return true
    }
}
