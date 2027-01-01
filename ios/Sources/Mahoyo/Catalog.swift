import UIKit

// The Steam archive has one 336×189 cover per CG group. A later unlocked
// variant can be the first available image, so only use a matching cover.
private final class CatalogImage:UIImageView {
    private var pending:BlockOperation?
    func reset() {
        pending?.cancel()
        pending = nil
        image = nil
    }
    func load(_ name:String,media:MediaStore,queue:OperationQueue,thumbnail:Bool = false,
              ready:(()->Void)? = nil) {
        reset()
        let job = BlockOperation()
        pending = job
        job.addExecutionBlock { [weak self,weak job] in
            guard let job, !job.isCancelled else { return }
            let result = autoreleasepool {
                media.catalogImage(name,cover:thumbnail)
            }
            guard !job.isCancelled else { return }
            DispatchQueue.main.async { [weak self] in
                guard let self, self.pending === job else { return }
                self.pending = nil
                self.image = result ?? UIImage(systemName:"photo.badge.exclamationmark")
                ready?()
            }
        }
        queue.addOperation(job)
    }
    deinit { pending?.cancel() }
}

private final class CatalogHeader:UICollectionReusableView {
    let art = CatalogImage()
    override init(frame:CGRect) {
        super.init(frame:frame)
        art.contentMode = .scaleAspectFit
        addSubview(art)
    }
    required init?(coder:NSCoder) { fatalError() }
    override func layoutSubviews() {
        super.layoutSubviews()
        art.frame = CGRect(x:0,y:8,width:min(bounds.width,244),height:bounds.height-12)
    }
    override func prepareForReuse() { super.prepareForReuse(); art.reset() }
}

private final class CatalogCard:UICollectionViewCell {
    let art = CatalogImage()
    private let title = UILabel(), badge = UILabel()
    private var archive = false
    override init(frame:CGRect) {
        super.init(frame:frame)
        isAccessibilityElement = true
        contentView.layer.cornerRadius = 11
        art.backgroundColor = UIColor(red:0.03,green:0.06,blue:0.11,alpha:1)
        art.clipsToBounds = true
        art.layer.cornerRadius = 6
        art.tintColor = UIColor(red:0.53,green:0.65,blue:0.78,alpha:1)
        title.textColor = UIColor(red:0.86,green:0.91,blue:0.98,alpha:1)
        badge.text = tr("archive_unread_badge")
        badge.backgroundColor = UIColor(red:1,green:0.82,blue:0.48,alpha:1)
        badge.textColor = .black
        badge.font = .systemFont(ofSize:12,weight:.bold)
        badge.textAlignment = .center
        badge.clipsToBounds = true
        badge.layer.cornerRadius = 5
        for v in [art,title,badge] { contentView.addSubview(v) }
    }
    required init?(coder:NSCoder) { fatalError() }
    override func prepareForReuse() { super.prepareForReuse(); art.reset() }
    override var isHighlighted:Bool { didSet { contentView.alpha = isHighlighted ? 0.64:1 } }
    func configure(_ item:Row,archive:Bool,selected:Bool,media:MediaStore,queue:OperationQueue) {
        self.archive = archive
        let count = Int(item.num("count"))
        let unlocked = archive ? item.flag("unlocked") : count>0
        let unread = archive && unlocked && !item.flag("read")
        let number = Int(item.num("id"))+1
        contentView.backgroundColor = unlocked ? UIColor(red:0.13,green:0.20,blue:0.30,alpha:1) : UIColor(red:0.06,green:0.11,blue:0.18,alpha:1)
        contentView.layer.borderWidth = selected || unread ? 2 : (archive ? 1:0)
        contentView.layer.borderColor = (unread ? badge.backgroundColor! : selected ? UIColor.systemTeal : art.tintColor.withAlphaComponent(0.42)).cgColor
        badge.isHidden = !unread
        title.textAlignment = archive ? .natural:.center
        title.font = archive ? .systemFont(ofSize:14) : .monospacedDigitSystemFont(ofSize:13,weight:.medium)
        title.numberOfLines = archive ? 3:1
        title.text = archive ? item.str("label") : String(format:"%03d",number)+(count>1 ? " · \(count)":"")
        title.alpha = unlocked ? 1:0.48
        accessibilityTraits = unlocked ? [.button]:[.button,.notEnabled]
        if unlocked {
            accessibilityLabel = archive ? item.str("label")+tr(unread ? "unread":"read") : String(format:tr("gallery_description"),number,count)
            art.contentMode = archive ? .scaleAspectFit:.scaleAspectFill
            art.load(item.str("preview"),media:media,queue:queue,thumbnail:!archive)
        } else {
            accessibilityLabel = tr("locked")
            art.reset()
            art.image = UIImage(systemName:"lock.fill",withConfiguration:UIImage.SymbolConfiguration(pointSize:23))
            art.contentMode = .center
        }
        setNeedsLayout()
    }
    override func layoutSubviews() {
        super.layoutSubviews()
        let w = bounds.width-12
        art.frame = CGRect(x:6,y:6,width:w,height:floor(w*9/16))
        title.frame = CGRect(x:10,y:art.frame.maxY+2,width:bounds.width-20,height:bounds.height-art.frame.maxY-6)
        let bw = ceil(badge.intrinsicContentSize.width)+16
        badge.frame = CGRect(x:art.frame.maxX-bw-5,y:11,width:bw,height:24)
    }
}

private final class CGViewer:UIScrollView,UIScrollViewDelegate {
    let art = CatalogImage()
    private var lastSize = CGSize.zero
    override init(frame:CGRect) {
        super.init(frame:frame)
        backgroundColor = UIColor(red:0.03,green:0.06,blue:0.11,alpha:1)
        delegate = self
        maximumZoomScale = 4
        contentInsetAdjustmentBehavior = .never
        art.contentMode = .scaleAspectFit
        addSubview(art)
        let tap = UITapGestureRecognizer(target:self,action:#selector(fit))
        tap.numberOfTapsRequired = 2
        addGestureRecognizer(tap)
    }
    required init?(coder:NSCoder) { fatalError() }
    func viewForZooming(in scrollView:UIScrollView) -> UIView? { art }
    func scrollViewDidZoom(_ scrollView:UIScrollView) {
        art.center = CGPoint(x:max(contentSize.width,bounds.width)/2,y:max(contentSize.height,bounds.height)/2)
    }
    override func layoutSubviews() {
        super.layoutSubviews()
        if lastSize != bounds.size { lastSize = bounds.size; fit() }
    }
    @objc func fit() {
        zoomScale = 1
        contentOffset = .zero
        guard let size = art.image?.size, size.width>0, size.height>0 else { return }
        let scale = min(bounds.width/size.width,bounds.height/size.height)
        let fit = CGSize(width:size.width*scale,height:size.height*scale)
        art.frame = CGRect(origin:.zero,size:fit)
        contentSize = fit
        scrollViewDidZoom(self)
    }
}

final class Catalog:UIView,UICollectionViewDataSource,UICollectionViewDelegateFlowLayout {
    private weak var player:Player?
    private let media:MediaStore
    private let archive:Bool
    private let queue = OperationQueue()
    private let bar = UIView(), title = UILabel(), count = UILabel()
    private let back = UIButton(type:.system), previous = UIButton(type:.system), nextButton = UIButton(type:.system), fit = UIButton(type:.system)
    private let flow = UICollectionViewFlowLayout()
    private let grid:UICollectionView
    private let viewer = CGViewer()
    private let spinner = UIActivityIndicatorView(style:.large)
    private var sections = [[Row]]()
    private var token = "", selection = ""
    private var focus:IndexPath?
    private var columns = 1
    private var detail:Bool { !viewer.isHidden }
    private var group = "-1"
    init(_ player:Player,archive:Bool) {
        self.player = player
        self.archive = archive
        media = player.canvas.media
        grid = UICollectionView(frame:.zero,collectionViewLayout:flow)
        super.init(frame:player.view.bounds)
        autoresizingMask = [.flexibleWidth,.flexibleHeight]
        backgroundColor = UIColor(red:0.043,green:0.078,blue:0.137,alpha:1)
        queue.maxConcurrentOperationCount = 2
        queue.qualityOfService = .userInitiated
        bar.backgroundColor = UIColor(red:0.10,green:0.16,blue:0.25,alpha:1)
        title.text = tr(archive ? "archive":"gallery")
        title.font = .systemFont(ofSize:20,weight:.semibold)
        title.textColor = .white
        count.font = .monospacedDigitSystemFont(ofSize:14,weight:.medium)
        count.textColor = .lightGray
        grid.backgroundColor = .clear
        grid.contentInsetAdjustmentBehavior = .never
        grid.alwaysBounceVertical = true
        grid.register(CatalogCard.self,forCellWithReuseIdentifier:"card")
        grid.register(CatalogHeader.self,forSupplementaryViewOfKind:UICollectionView.elementKindSectionHeader,withReuseIdentifier:"header")
        grid.dataSource = self
        grid.delegate = self
        grid.isPrefetchingEnabled = false
        flow.minimumLineSpacing = 8
        flow.minimumInteritemSpacing = 8
        viewer.isHidden = true
        spinner.hidesWhenStopped = true
        spinner.color = .white
        for v in [bar,grid,viewer,spinner] { addSubview(v) }
        for v in [title,count,back,previous,nextButton,fit] { bar.addSubview(v) }
        func icon(_ b:UIButton,_ symbol:String,_ label:String,_ action:@escaping ()->Void) {
            b.tintColor = .white
            b.setImage(UIImage(systemName:symbol),for:.normal)
            b.accessibilityLabel = tr(label)
            b.addAction(UIAction { _ in action() },for:.touchUpInside)
        }
        icon(back,"chevron.left","return_title") { [weak player] in player?.closePanel() }
        icon(previous,"chevron.backward","previous_variant") { [weak self] in self?.variant(-1) }
        icon(nextButton,"chevron.forward","next_variant") { [weak self] in self?.variant(1) }
        icon(fit,"arrow.up.left.and.arrow.down.right","fit") { [weak self] in self?.viewer.fit() }
    }
    required init?(coder:NSCoder) { fatalError() }
    deinit { queue.cancelAllOperations() }

    override func layoutSubviews() {
        super.layoutSubviews()
        let box = bounds.inset(by:safeAreaInsets)
        guard box.width>48 && box.height>56 else { return }
        bar.frame = CGRect(x:0,y:0,width:bounds.width,height:box.minY+52)
        back.frame = CGRect(x:box.minX+4,y:box.minY+2,width:48,height:48)
        let space:CGFloat = detail ? 198:8
        title.frame = CGRect(x:back.frame.maxX,y:box.minY,width:max(0,box.width-52-space),height:52)
        count.frame = CGRect(x:box.maxX-194,y:box.minY,width:58,height:52)
        for (i,b) in [previous,nextButton,fit].enumerated() {
            b.frame = CGRect(x:box.maxX-136+CGFloat(i)*44,y:box.minY+2,width:44,height:48)
        }
        let body = CGRect(x:box.minX,y:bar.frame.maxY,width:box.width,height:box.height-52)
        viewer.frame = body
        spinner.center = CGPoint(x:body.midX,y:body.midY)
        let pad:CGFloat = archive ? 16:12
        columns = max(1,min(archive ? 7:8,Int((body.width-2*pad)/(archive ? 208:196))))
        let w = floor((body.width-2*pad+8)/CGFloat(columns))-8
        flow.sectionInset = UIEdgeInsets(top:archive ? 4:12,left:pad,bottom:16,right:pad)
        flow.itemSize = CGSize(width:w,height:floor((w-12)*9/16)+(archive ? 68:36))
        flow.headerReferenceSize = archive ? CGSize(width:body.width,height:66):.zero
        grid.frame = body
    }

    func update(_ data:Row) {
        let version = data.str("id")
        let newGroup = data.str("group","-1")
        let key = version+" "+newGroup+" "+data.str("variant")
        guard key != selection else { return }
        selection = key
        if version != token {
            token = version
            sections.removeAll()
            focus = nil
            let target = Int(data.num(archive ? "selected":"focus",-1))
            for item in data.rows(archive ? "entries":"groups") {
                if sections.isEmpty || (archive && sections.last?.first?.str("group") != item.str("group")) { sections.append([]) }
                let section = sections.count-1
                if Int(item.num("id")) == target { focus = IndexPath(item:sections[section].count,section:section) }
                sections[section].append(item)
            }
            grid.reloadData()
            if let focus {
                layoutIfNeeded()
                grid.scrollToItem(at:focus,at:.centeredVertically,animated:false)
            }
        }
        group = newGroup
        let show = !archive && data.num("group",-1)>=0
        viewer.isHidden = !show
        grid.isHidden = show
        for b in [previous,nextButton,fit,count] { b.isHidden = !show }
        back.accessibilityLabel = tr(show ? "back_list":data.num("checkpoint")>0 ? "back_teatime":"return_title")
        setNeedsLayout()
        viewer.art.reset()
        spinner.stopAnimating()
        if show {
            let variants = data.rows("variants")
            guard let i = variants.firstIndex(where:{ $0.str("index")==data.str("variant") }) else { return }
            count.text = "\(i+1) / \(variants.count)"
            previous.isEnabled = variants.count>1
            nextButton.isEnabled = previous.isEnabled
            spinner.startAnimating()
            viewer.art.load(variants[i].str("name"),media:media,queue:queue) { [weak self] in
                self?.viewer.fit()
                self?.spinner.stopAnimating()
            }
        }
    }
    func key(_ key:UIKeyboardHIDUsage,confirm:Bool) -> Bool {
        if detail {
            if key == .keyboardLeftArrow || key == .keyboardUpArrow { variant(-1) }
            else if key == .keyboardRightArrow || key == .keyboardDownArrow || confirm { variant(1) }
            else if key == .keyboardF { viewer.fit() }
            else { return false }
            return true
        }
        let items = sections.indices.flatMap { section in
            sections[section].indices.map { IndexPath(item:$0,section:section) }
        }
        guard !items.isEmpty else { return true }
        let start = focus.flatMap { items.firstIndex(of:$0) }
        if confirm,let start {
            collectionView(grid,didSelectItemAt:items[start])
            return true
        }
        let step:Int
        switch key {
        case .keyboardLeftArrow: step = -1
        case .keyboardRightArrow: step = 1
        case .keyboardUpArrow: step = -columns
        case .keyboardDownArrow: step = columns
        case .keyboardPageUp,.keyboardPageDown:
            let rows = max(1,Int(grid.bounds.height/(flow.itemSize.height+8)))
            step = columns*rows*(key == .keyboardPageDown ? 1:-1)
        default: if !confirm { return false }; step = 1
        }
        let old = focus
        let pos = start.map { max(0,min(items.count-1,$0+step)) } ?? items.firstIndex(where:{ collectionView(grid,shouldSelectItemAt:$0) }) ?? 0
        let dest = items[pos]
        if old != dest {
            focus = dest
            grid.reloadItems(at:[old,dest].compactMap { $0 })
            grid.scrollToItem(at:dest,at:.centeredVertically,animated:false)
        }
        return true
    }
    private func variant(_ step:Int) {
        guard detail,nextButton.isEnabled else { return }
        player?.command("galleryAction",token+(step>0 ? " next ":" previous ")+group)
    }
    func numberOfSections(in collectionView:UICollectionView) -> Int { sections.count }
    func collectionView(_ view:UICollectionView,numberOfItemsInSection section:Int) -> Int { sections[section].count }
    func collectionView(_ view:UICollectionView,viewForSupplementaryElementOfKind kind:String,at index:IndexPath) -> UICollectionReusableView {
        let h = view.dequeueReusableSupplementaryView(ofKind:kind,withReuseIdentifier:"header",for:index) as! CatalogHeader
        h.art.load(sections[index.section][0].str("header"),media:media,queue:queue)
        return h
    }
    func collectionView(_ view:UICollectionView,cellForItemAt index:IndexPath) -> UICollectionViewCell {
        let cell = view.dequeueReusableCell(withReuseIdentifier:"card",for:index) as! CatalogCard
        cell.configure(sections[index.section][index.item],archive:archive,selected:index==focus,media:media,queue:queue)
        return cell
    }
    func collectionView(_ view:UICollectionView,shouldSelectItemAt index:IndexPath) -> Bool {
        let item = sections[index.section][index.item]
        return archive ? item.flag("unlocked") : item.num("count")>0
    }
    func collectionView(_ view:UICollectionView,didSelectItemAt index:IndexPath) {
        guard collectionView(view,shouldSelectItemAt:index) else { return }
        let prior = focus
        focus = index
        if prior != index { grid.reloadItems(at:[prior,index].compactMap { $0 }) }
        let id = sections[index.section][index.item].str("id")
        player?.command(archive ? "archivePlay":"galleryAction",token+(archive ? " ":" select ")+id)
    }
}
