import UIKit

private final class SlotCard:UIButton {
    private let number = UILabel(), date = UILabel(), empty = UILabel()
    private let image = UIImageView()
    private static let timestamp:DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier:"en_US_POSIX")
        formatter.dateFormat = "yy.MM.dd HH:mm"
        return formatter
    }()

    init(player:Player,saving:Bool) {
        super.init(frame:.zero)
        layer.cornerRadius = 7
        layer.borderWidth = 1
        layer.borderColor = UIColor(white:1,alpha:0.16).cgColor
        number.font = .monospacedDigitSystemFont(ofSize:13,weight:.semibold)
        number.textColor = .white
        date.font = .monospacedDigitSystemFont(ofSize:12,weight:.regular)
        date.textColor = UIColor(red:0.77,green:0.86,blue:0.95,alpha:1)
        date.textAlignment = .right
        empty.textAlignment = .center
        empty.textColor = date.textColor
        empty.font = .systemFont(ofSize:13,weight:.medium)
        empty.text = tr("unsaved")
        image.contentMode = .scaleAspectFit
        image.backgroundColor = UIColor(white:0,alpha:0.28)
        image.clipsToBounds = true
        image.layer.cornerRadius = 3
        for v in [number,date,empty] { v.adjustsFontSizeToFitWidth = true; v.minimumScaleFactor = 0.63 }
        for v in [number,date,image,empty] { addSubview(v) }
        addAction(UIAction { [weak player,weak self] _ in
            guard let self else { return }
            player?.selectSlot(tag,saving:saving)
        },for:.touchUpInside)
        addGestureRecognizer(UILongPressGestureRecognizer(target:player,action:#selector(Player.deleteSlot(_:))))
    }
    required init?(coder:NSCoder) { fatalError() }

    func bind(_ slot:Int,saving:Bool,modified:Date?,thumbnail:UIImage?) {
        tag = slot
        let occupied = modified != nil
        number.text = String(format:"%03d",slot)
        date.text = modified.map { Self.timestamp.string(from:$0) }
        image.image = thumbnail
        empty.isHidden = occupied
        isEnabled = saving || occupied
        backgroundColor = occupied ? UIColor(red:0.16,green:0.27,blue:0.37,alpha:1) : UIColor(red:0.095,green:0.17,blue:0.25,alpha:1)
        alpha = isEnabled ? 1:0.65
        accessibilityLabel = String(format:tr("slot_number"),slot)+" · "+(date.text ?? tr("unsaved"))
        accessibilityHint = occupied ? tr("save_slot_long_press"):nil
    }
    override func layoutSubviews() {
        super.layoutSubviews()
        let w = bounds.width
        let top:CGFloat = bounds.height<80 ? 17:22
        number.frame = CGRect(x:6,y:0,width:26,height:top)
        date.frame = CGRect(x:34,y:0,width:max(0,w-40),height:top)
        image.frame = CGRect(x:4,y:top,width:w-8,height:bounds.height-top-4)
        empty.frame = image.frame.insetBy(dx:3,dy:0)
    }
    override var isHighlighted:Bool {
        didSet { if isEnabled { alpha = isHighlighted ? 0.65:1 } }
    }
}

final class SlotPanel:UIView {
    private weak var player:Player?
    private let saving:Bool
    private let grid = UIScrollView(), header = UIStackView(), pages = UIStackView()
    private var cards = [SlotCard]()
    private var tabs = [UIButton]()
    private var page = 0
    private let loader = OperationQueue()
    private var request = 0

    init(_ player:Player,saving:Bool) {
        self.player = player
        self.saving = saving
        super.init(frame:player.view.bounds)
        autoresizingMask = [.flexibleWidth,.flexibleHeight]
        backgroundColor = UIColor(red:0.043,green:0.078,blue:0.137,alpha:1)
        loader.maxConcurrentOperationCount = 1
        loader.qualityOfService = .userInitiated
        grid.contentInsetAdjustmentBehavior = .never
        let title = player.label(tr(saving ? "save":"load"),20)
        title.numberOfLines = 1
        title.adjustsFontSizeToFitWidth = true
        header.spacing = 16
        header.addArrangedSubview(title)
        header.addArrangedSubview(UIView())
        if CloudSession.enabled {
            header.addArrangedSubview(player.button(tr("cloud_sync_now")) { [weak player] in player?.syncCloud(manual:true) })
        }
        header.addArrangedSubview(player.button(tr("save_zip_export")) { [weak player] in player?.exportSaves() })
        header.addArrangedSubview(player.button(tr("save_zip_import")) { [weak player] in player?.importSaves() })
        let close = player.button("") { [weak player] in player?.closePanel() }
        close.tintColor = .white
        close.setImage(UIImage(systemName:"xmark"),for:.normal)
        close.accessibilityLabel = tr("close")
        close.widthAnchor.constraint(equalToConstant:44).isActive = true
        header.addArrangedSubview(close)
        pages.distribution = .fillEqually
        pages.spacing = 4
        for i in -1...ManualSlots.pages {
            let b = player.button("") { [weak self] in
                guard let self else { return }
                show(i<0 ? page-1:i==ManualSlots.pages ? page+1:i)
            }
            if i<0 || i==ManualSlots.pages {
                b.tintColor = UIColor(red:0.49,green:0.84,blue:0.92,alpha:1)
                b.setImage(UIImage(systemName:i<0 ? "chevron.left":"chevron.right"),for:.normal)
                b.accessibilityLabel = tr(i<0 ? "previous_page":"next_page")
            } else {
                b.setTitle(String(i+1),for:.normal)
                tabs.append(b)
            }
            pages.addArrangedSubview(b)
        }
        for _ in 0..<ManualSlots.perPage {
            let card = SlotCard(player:player,saving:saving)
            cards.append(card)
            grid.addSubview(card)
        }
        for v in [header,grid,pages] { addSubview(v) }
        player.installClosingGesture(self,grid)
        show(prefs.integer(forKey:"manualSlotPage"))
    }
    required init?(coder:NSCoder) { fatalError() }
    deinit { loader.cancelAllOperations() }

    override func layoutSubviews() {
        super.layoutSubviews()
        let box = bounds.inset(by:safeAreaInsets).insetBy(dx:12,dy:0)
        guard box.width>0 && box.height>100 else { return }
        header.frame = CGRect(x:box.minX,y:box.minY,width:box.width,height:48)
        let width = min(560,box.width)
        pages.frame = CGRect(x:box.midX-width/2,y:box.maxY-44,width:width,height:44)
        let gap:CGFloat = box.height<500 ? 5:10
        let h = max(52,floor((box.height-92-gap*5)/CGFloat(ManualSlots.rows)))
        let w = floor(min((box.width-4*gap)/CGFloat(ManualSlots.columns),max(102,h*1.65)))
        let extent = CGFloat(ManualSlots.columns)*(w+gap)-gap
        grid.frame = CGRect(x:box.midX-extent/2,y:header.frame.maxY,width:extent,height:box.height-92)
        grid.contentSize = CGSize(width:extent,height:CGFloat(ManualSlots.rows)*(h+gap)+gap)
        for (i,b) in cards.enumerated() {
            b.frame = CGRect(x:CGFloat(i%ManualSlots.columns)*(w+gap),y:gap+CGFloat(i/ManualSlots.columns)*(h+gap),width:w,height:h)
        }
    }
    func turn(_ delta:Int) { show(page+delta) }
    func reload() { show(page) }
    private func show(_ value:Int) {
        player?.keyboard.clearFocus()
        page = (value+ManualSlots.pages)%ManualSlots.pages
        prefs.set(page,forKey:"manualSlotPage")
        request += 1
        let id = request
        for (i,b) in tabs.enumerated() {
            b.accessibilityTraits = i==page ? [.button,.selected]:[.button]
            b.backgroundColor = i==page ? UIColor(red:0.10,green:0.33,blue:0.42,alpha:1) : .clear
            b.setTitleColor(i==page ? .white:UIColor(red:0.62,green:0.70,blue:0.79,alpha:1),for:.normal)
        }
        grid.contentOffset = .zero
        let range = ManualSlots.slots(on:page)
        for b in cards { b.isHidden = true }
        loader.cancelAllOperations()
        loader.addOperation { [weak self] in
            for (i,slot) in range.enumerated() {
                let file = slotsURL.appendingPathComponent("slot\(slot).whs")
                let date = try? file.resourceValues(forKeys:[.contentModificationDateKey]).contentModificationDate
                let thumb = date == nil ? nil : UIImage(contentsOfFile:file.deletingPathExtension().appendingPathExtension("jpg").path)
                DispatchQueue.main.async { [weak self] in
                    guard let self,self.request==id else { return }
                    cards[i].bind(slot,saving:saving,modified:date,thumbnail:thumb)
                    cards[i].isHidden = false
                }
            }
        }
    }
}
