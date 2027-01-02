import UIKit

extension Player {
    func dragReader(_ gesture:UIPanGestureRecognizer,delta:CGPoint) {
        if gesture.state == .began {
            opening = ReaderPull()
            draggingFromPanel = canvas.viewport.panel.contains(dragStart)
        }
        if opening.page == nil && draggingFromPanel && abs(delta.y)>abs(delta.x)*1.5 {
            remainingY += canvas.scroll(delta.y-priorY)
        } else {
            remainingY += delta.y-priorY
        }
        priorY = delta.y
        let started = opening.page != nil
        opening.move(CGPoint(x:delta.x,y:remainingY))
        guard let page = opening.page else { return }
        if !started {
            guard panel == nil else { return }
            previewing = true
            switch page {
            case .settings: settings()
            case .history: history()
            case .save: slots(true)
            case .load: slots(false)
            }
            previewing = false
            panel?.isUserInteractionEnabled = false
            panel?.layoutIfNeeded()
        }
        guard let panel, panelID==page.rawValue else { return }
        let position = opening.position(view.bounds.size,closing:false)
        panel.transform = CGAffineTransform(translationX:position.x,y:position.y)
        if [.ended,.cancelled,.failed].contains(gesture.state) {
            let accepted = gesture.state == .ended && opening.accepted
            finishPull(page,opening:true,commit:accepted)
        }
    }
    func installClosingGesture(_ overlay:UIView,_ scroll:UIScrollView) {
        panelScroll = scroll
        let pull = UIPanGestureRecognizer(target:self,action:#selector(dragPanel))
        pull.maximumNumberOfTouches = 1
        pull.delegate = self
        overlay.addGestureRecognizer(pull)
        scroll.bounces = false
    }
    func gestureRecognizer(_ gestureRecognizer:UIGestureRecognizer,shouldRecognizeSimultaneouslyWith otherGestureRecognizer:UIGestureRecognizer) -> Bool {
        guard let scroll = panelScroll else { return false }
        return gestureRecognizer.view === panel && otherGestureRecognizer === scroll.panGestureRecognizer
    }
    func gestureRecognizer(_ gestureRecognizer:UIGestureRecognizer,shouldReceive touch:UITouch) -> Bool {
        if gestureRecognizer.view === panel {
            var node = touch.view
            while let item = node, item !== panel {
                if item is UISlider || item is UISegmentedControl || item is UISwitch { return false }
                node = item.superview
            }
        }
        return true
    }
    @objc private func dragPanel(_ g:UIPanGestureRecognizer) {
        defer {
            if [.ended,.cancelled,.failed].contains(g.state) { closing = ReaderPull() }
        }
        guard let panel, panel === g.view, (panel as? HistoryPanel)?.restoring != true, let page = ReaderPull.Page(rawValue:panelID) else { return }
        let delta = g.translation(in:view)
        if g.state == .began { closing = ReaderPull(); closingOrigin = .zero }
        if closing.page == nil && !page.horizontal, let scroll = panelScroll {
            let bottom = max(0,scroll.contentSize.height-scroll.bounds.height)
            let atEdge = page == .history ? scroll.contentOffset.y>=bottom-0.5 : scroll.contentOffset.y<=0.5
            if !atEdge { closingOrigin = delta; return }
        }
        let motion = CGPoint(x:delta.x-closingOrigin.x,y:delta.y-closingOrigin.y)
        closing.move(motion,closing:page)
        guard closing.page != nil else { return }
        panelScroll?.isScrollEnabled = false
        let position = closing.position(view.bounds.size,closing:true)
        panel.transform = CGAffineTransform(translationX:position.x,y:position.y)
        if [.ended,.cancelled,.failed].contains(g.state) {
            let accepted = g.state == .ended && closing.accepted
            finishPull(page,opening:false,commit:accepted)
        }
    }
    private func finishPull(_ page:ReaderPull.Page,opening:Bool,commit:Bool) {
        guard let overlay = panel else { return }
        let visible = opening == commit
        let extent = page.extent(view.bounds.size)
        let final = page.offset(visible ? 0:extent)
        let duration = opening ? (commit ? 0.22:0.16) : (commit ? 0.18:0.15)
        overlay.isUserInteractionEnabled = false
        UIView.animate(withDuration:duration,delay:0,options:[.curveEaseOut,.beginFromCurrentState],animations:{
            overlay.transform = CGAffineTransform(translationX:final.x,y:final.y)
        }) { [weak self,weak overlay] _ in
            guard let self, let overlay, overlay === self.panel else { return }
            self.panelScroll?.isScrollEnabled = true
            overlay.isUserInteractionEnabled = true
            if !visible { self.closePanel() }
            else if opening && page == .history {
                // Preview is read-only. Enter history once, after the gesture commits.
                self.history()
            }
        }
    }
}
