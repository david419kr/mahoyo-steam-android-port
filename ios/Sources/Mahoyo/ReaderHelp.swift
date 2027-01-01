import UIKit

final class ReaderHelp:UIView {
    private static let rows = [
        ("hand.tap","help_two_fingers"), ("hand.tap.fill","help_hold"),
        ("arrow.down","help_down"), ("arrow.up","help_up"),
        ("arrow.right","help_right"), ("arrow.left","help_left"),
        ("arrow.up.left.and.arrow.down.right","help_pinch"), ("arrow.up.and.down","help_resize_panel")
    ]
    private let card = UIView()
    private let title = UILabel()
    private let scroll = UIScrollView()
    private let guide = UIStackView()
    private let check = UIButton(type:.custom)
    private let close = UIButton(type:.system)
    private var columns = 0
    func dismissGuide() { close.sendActions(for:.touchUpInside) }
    var dismissed:(()->Void)?

    init() {
        super.init(frame:.zero)
        accessibilityViewIsModal = true
        backgroundColor = UIColor.black.withAlphaComponent(0.32)
        card.backgroundColor = UIColor(red:0.055,green:0.11,blue:0.185,alpha:0.97)
        card.layer.cornerRadius = 16
        card.layer.borderWidth = 1
        card.layer.borderColor = UIColor(red:0.53,green:0.66,blue:0.79,alpha:0.45).cgColor
        addSubview(card)
        title.text = tr("help_title")
        title.font = .systemFont(ofSize:20,weight:.semibold)
        title.textColor = .white
        title.accessibilityTraits = .header
        card.addSubview(title)
        card.addSubview(scroll)
        scroll.addSubview(guide)
        guide.axis = .vertical
        guide.spacing = 5
        guide.translatesAutoresizingMaskIntoConstraints = false
        let content = scroll.contentLayoutGuide
        NSLayoutConstraint.activate([
            guide.leadingAnchor.constraint(equalTo:content.leadingAnchor),
            guide.trailingAnchor.constraint(equalTo:content.trailingAnchor),
            guide.topAnchor.constraint(equalTo:content.topAnchor),
            guide.bottomAnchor.constraint(equalTo:content.bottomAnchor),
            guide.widthAnchor.constraint(equalTo:scroll.frameLayoutGuide.widthAnchor)])
        check.setTitle("  "+tr("help_hide"),for:.normal)
        check.setImage(UIImage(systemName:"square"),for:.normal)
        check.setImage(UIImage(systemName:"checkmark.square.fill"),for:.selected)
        check.tintColor = .white
        check.titleLabel?.font = .systemFont(ofSize:15)
        check.contentHorizontalAlignment = .leading
        check.accessibilityLabel = tr("help_hide")
        check.addAction(UIAction { [weak self] _ in
            guard let self else { return }
            self.check.isSelected.toggle()
            self.check.accessibilityTraits = self.check.isSelected ? [.button,.selected] : .button
        },for:.touchUpInside)
        close.setTitle(tr("close"),for:.normal)
        close.titleLabel?.font = .systemFont(ofSize:16,weight:.semibold)
        close.backgroundColor = UIColor(red:0.23,green:0.44,blue:0.64,alpha:1)
        close.layer.cornerRadius = 9
        close.tintColor = .white
        close.addAction(UIAction { [weak self] _ in
            guard let self else { return }
            prefs.set(self.check.isSelected,forKey:"hideReaderHelp")
            self.dismissed?()
        },for:.touchUpInside)
        card.addSubview(check)
        card.addSubview(close)
    }
    required init?(coder:NSCoder) { fatalError() }
    override func layoutSubviews() {
        super.layoutSubviews()
        let safe = bounds.inset(by:safeAreaInsets)
        let w = min(760,min(bounds.width*0.84,safe.width-16))
        let h = min(640,min(bounds.height*0.82,safe.height-12))
        guard w>0,h>0 else { return }
        card.frame = CGRect(x:safe.midX-w/2,y:safe.midY-h/2,width:w,height:h)
        title.frame = CGRect(x:20,y:9,width:w-40,height:36)
        scroll.frame = CGRect(x:20,y:49,width:w-40,height:max(0,h-113))
        let actionWidth = min(w*0.33,175)
        check.frame = CGRect(x:20,y:h-55,width:w-actionWidth-44,height:44)
        close.frame = CGRect(x:w-actionWidth-16,y:h-55,width:actionWidth,height:44)
        let count = w>=620 ? 2:1
        guard columns != count else { return }
        columns = count
        guide.arrangedSubviews.forEach { $0.removeFromSuperview() }
        for start in stride(from:0,to:Self.rows.count,by:columns) {
            let pair = UIStackView()
            pair.spacing = 12
            pair.distribution = .fillEqually
            for (icon,key) in Self.rows[start..<(start+columns)] {
                let image = UIImageView(image:UIImage(systemName:icon))
                image.tintColor = UIColor(red:0.6,green:0.82,blue:1,alpha:1)
                image.contentMode = .scaleAspectFit
                image.widthAnchor.constraint(equalToConstant:21).isActive = true
                let text = UILabel()
                text.font = .systemFont(ofSize:15)
                text.numberOfLines = 0
                text.textColor = .white
                let caption = tr(key)
                text.text = caption.first.map { "↓↑→←".contains($0) } == true
                    ? String(caption.dropFirst()).trimmingCharacters(in:.whitespaces) : caption
                let item = UIStackView(arrangedSubviews:[image,text])
                item.spacing = 10
                item.alignment = .center
                item.heightAnchor.constraint(greaterThanOrEqualToConstant:34).isActive = true
                pair.addArrangedSubview(item)
            }
            guide.addArrangedSubview(pair)
        }
        let note = UILabel()
        note.numberOfLines = 0
        note.font = .systemFont(ofSize:13)
        note.textColor = UIColor(red:0.71,green:0.79,blue:0.89,alpha:1)
        note.text = tr("help_scroll")
        guide.addArrangedSubview(note)
    }
}

extension Player {
    func offerHelp(_ s:Row) {
        guard !Self.didOfferHelp, !Self.suppressedAtLaunch, !prefs.bool(forKey:"hideReaderHelp"),
              s.str("scene")=="play", s.str("waiting")=="input", s.str("version")==scene.str("version"),
              s.row("transition").isEmpty, s.row("movie").isEmpty, s.row("choice").isEmpty,
              !s.row("inputRegion").flag("active"), !canvas.hideText, !held, !s.flag("skipping"),
              !s.flag("automatic"), panel == nil, presentedViewController == nil, view.window != nil else { return }
        Self.didOfferHelp = true
        let overlay = ReaderHelp()
        overlay.frame = view.bounds
        overlay.autoresizingMask = [.flexibleWidth,.flexibleHeight]
        overlay.dismissed = { [weak self,weak overlay] in
            self?.help = nil
            UIView.animate(withDuration:0.16,animations:{ overlay?.alpha = 0 }) { _ in overlay?.removeFromSuperview() }
        }
        help = overlay
        overlay.alpha = 0
        view.addSubview(overlay)
        UIView.animate(withDuration:0.18) { overlay.alpha = 1 }
        UIAccessibility.post(notification:.screenChanged,argument:overlay)
    }
}
