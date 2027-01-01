import UIKit

private struct HistoryEntry {
    let start:Int
    let count:Int
    let text:String
    let hasVoice:Bool
    let voiceIssue:String?
    let rewindable:Bool

    init(_ group:[Row]) {
        start = Int(group[0].num("index"))
        count = group.count
        text = group.map { row in
            String(repeating:"\n",count:Int(row.num("leadingBreaks"))) +
                (row.flag("initialItalic") ? "@i":"@r") + row.str("text")
        }.joined()
        rewindable = group.last?.flag("endsGroup")==true && group.allSatisfy { $0.flag("rewindAvailable") }
        var any = false
        var issue:String?
        for row in group {
            let voices = row.rows("voices").filter { $0.flag("active") && !$0.str("name").isEmpty }
            if voices.isEmpty { continue }
            any = true
            if voices.contains(where:{ $0.num("backend",-1) != 0 }) { issue = "voice_unsupported" }
            else if voices.count>1 { issue = "voices_unsupported" }
            else if !voices[0].flag("available") { issue = "voice_missing" }
        }
        hasVoice = any
        voiceIssue = issue
    }
    func payload(_ revision:String) -> String { "\(revision) \(start) \(count)" }
}

private final class HistoryButton:UIButton {
    init(_ name:String,_ label:String) {
        super.init(frame:.zero)
        tintColor = UIColor(red:0.90,green:0.93,blue:0.98,alpha:1)
        backgroundColor = UIColor(red:0.17,green:0.29,blue:0.42,alpha:0.7)
        layer.cornerRadius = 12
        symbol(name,label)
    }
    required init?(coder:NSCoder) { fatalError() }
    func symbol(_ name:String,_ label:String) {
        setImage(UIImage(systemName:name,withConfiguration:UIImage.SymbolConfiguration(pointSize:19,weight:.medium)),for:.normal)
        accessibilityLabel = tr(label)
    }
    override var isHighlighted:Bool {
        didSet { backgroundColor = isHighlighted ? UIColor(red:0.28,green:0.44,blue:0.64,alpha:0.9) : UIColor(red:0.17,green:0.29,blue:0.42,alpha:0.7) }
    }
}

private final class HistoryText:UIView {
    var layout:GameTextLayout?
    var media:MediaStore?
    override func draw(_ rect:CGRect) {
        guard let layout, let media else { return }
        media.dialogueFont(language).draw(layout,media)
    }
}

private final class HistoryCell:UITableViewCell {
    private let message = HistoryText()
    private let note = UILabel()
    private let voice = HistoryButton("play.fill","voice_play")
    private let rewind = HistoryButton("arrow.counterclockwise","history_rewind")
    private weak var history:HistoryPanel?
    private var entry:HistoryEntry?
    static let fontSize:CGFloat = 18
    static let inset:CGFloat = 14
    static let actionColumn:CGFloat = 64
    static func height(_ entry:HistoryEntry,_ layout:GameTextLayout) -> CGFloat {
        let text = layout.height(.max)+(entry.voiceIssue == nil ? 0:34)
        return 2*inset+max(text,entry.hasVoice ? 96:44)
    }
    override init(style:UITableViewCell.CellStyle,reuseIdentifier:String?) {
        super.init(style:style,reuseIdentifier:reuseIdentifier)
        backgroundColor = .clear
        selectionStyle = .none
        message.isOpaque = false
        message.isAccessibilityElement = true
        message.accessibilityTraits = .staticText
        message.contentMode = .redraw
        note.textColor = UIColor(red:0.66,green:0.74,blue:0.84,alpha:1)
        note.font = .systemFont(ofSize:11)
        note.numberOfLines = 2
        for v in [message,note,voice,rewind] { contentView.addSubview(v) }
        voice.addAction(UIAction { [weak self] _ in
            guard let self,let entry else { return }
            history?.play(entry)
        },for:.touchUpInside)
        rewind.addAction(UIAction { [weak self] _ in
            guard let self,let entry else { return }
            history?.confirmRewind(entry)
        },for:.touchUpInside)
    }
    required init?(coder:NSCoder) { fatalError() }
    func bind(_ entry:HistoryEntry,_ layout:GameTextLayout,_ history:HistoryPanel) {
        self.entry = entry
        self.history = history
        message.layout = layout
        message.media = history.media
        message.accessibilityLabel = plain(entry.text)
        message.setNeedsDisplay()
        note.text = entry.voiceIssue.map(tr)
        voice.isHidden = !entry.hasVoice
        rewind.isEnabled = entry.rewindable
        rewind.alpha = entry.rewindable ? 1:0.4
        rewind.accessibilityLabel = tr(entry.rewindable ? "history_rewind":"history_rewind_unavailable")
        updatePlayback()
        setNeedsLayout()
    }
    func updatePlayback() {
        guard let entry,let history else { return }
        let playing = history.playing(entry)
        voice.isEnabled = playing || entry.voiceIssue == nil
        voice.alpha = voice.isEnabled ? 1:0.4
        voice.symbol(playing ? "stop.fill":"play.fill",playing ? "voice_stop":entry.voiceIssue ?? "voice_play")
        contentView.backgroundColor = playing ? UIColor(red:0.18,green:0.32,blue:0.47,alpha:0.27) : .clear
        contentView.layer.borderColor = UIColor(red:0.53,green:0.69,blue:0.85,alpha:1).cgColor
        contentView.layer.borderWidth = playing ? 1:0
    }
    override func layoutSubviews() {
        super.layoutSubviews()
        let w = contentView.bounds.width
        let textHeight = message.layout?.height(.max) ?? 0
        message.frame = CGRect(x:Self.inset,y:Self.inset,width:max(0,w-Self.inset-Self.actionColumn),height:textHeight)
        note.frame = CGRect(x:Self.inset,y:message.frame.maxY+4,width:message.bounds.width,height:30)
        voice.frame = CGRect(x:w-Self.actionColumn,y:Self.inset,width:44,height:44)
        rewind.frame = voice.frame.offsetBy(dx:0,dy:voice.isHidden ? 0:52)
    }
}

final class HistoryPanel:UIView,UITableViewDelegate,UITableViewDataSource {
    private weak var player:Player?
    fileprivate let media:MediaStore
    private let entries:[HistoryEntry]
    private var layouts = [GameTextLayout]()
    private let table = UITableView(frame:.zero,style:.plain)
    private let title = UILabel(), empty = UILabel()
    private let back = HistoryButton("arrow.left","history_close"), close = HistoryButton("xmark","close")
    private var lastBox = CGRect.zero
    private var replayRow:Int?
    private var stopKey:String?
    private(set) var restoring = false

    init(_ player:Player,_ groups:[[Row]]) {
        self.player = player
        media = player.canvas.media
        entries = groups.map(HistoryEntry.init)
        super.init(frame:player.view.bounds)
        autoresizingMask = [.flexibleWidth,.flexibleHeight]
        backgroundColor = UIColor(red:0.043,green:0.078,blue:0.137,alpha:0.80)
        title.text = tr("history")
        title.font = .systemFont(ofSize:20,weight:.semibold)
        title.textColor = .white
        empty.text = tr("history_empty")
        empty.textColor = .lightGray
        empty.textAlignment = .center
        empty.isHidden = !entries.isEmpty
        for button in [back,close] {
            button.addAction(UIAction { [weak player] _ in player?.closePanel() },for:.touchUpInside)
        }
        table.contentInsetAdjustmentBehavior = .never
        table.backgroundColor = .clear
        table.separatorStyle = .none
        table.allowsSelection = false
        table.estimatedRowHeight = 0
        table.register(HistoryCell.self,forCellReuseIdentifier:"line")
        table.delegate = self
        table.dataSource = self
        for v in [back,title,close,table,empty] { addSubview(v) }
        player.installClosingGesture(self,table)
    }
    required init?(coder:NSCoder) { fatalError() }

    override func layoutSubviews() {
        super.layoutSubviews()
        let content = player?.canvas.viewport.content ?? bounds
        let box = content.intersection(bounds.inset(by:safeAreaInsets)).insetBy(dx:12,dy:0)
        guard box.width>120,box.height>84,box != lastBox else { return }
        let atBottom = lastBox.isEmpty || table.contentOffset.y+table.bounds.height >= table.contentSize.height-1
        let widthChanged = box.width != lastBox.width
        lastBox = box
        back.frame = CGRect(x:box.minX,y:box.minY+8,width:44,height:44)
        close.frame = CGRect(x:box.maxX-44,y:box.minY+8,width:44,height:44)
        title.frame = CGRect(x:back.frame.maxX+14,y:back.frame.minY,width:box.width-116,height:44)
        let body = CGRect(x:box.minX,y:box.minY+64,width:box.width,height:box.height-84)
        empty.frame = body
        // Resolve wrapping before scrolling. Estimated cell heights would move
        // the bottom after the last multiline entry has already appeared.
        if widthChanged {
            let width = box.width-HistoryCell.inset-HistoryCell.actionColumn-HistoryCell.fontSize
            let map = media.dialogueFont(language).map
            layouts = entries.map { GameTextLayout($0.text,font:map,size:HistoryCell.fontSize,width:width) }
        }
        let height = zip(entries,layouts).reduce(CGFloat(0)) { $0+HistoryCell.height($1.0,$1.1) }
        let h = min(height,body.height)
        table.frame = CGRect(x:body.minX,y:body.maxY-h,width:box.width,height:h)
        if widthChanged { table.reloadData() }
        table.layoutIfNeeded()
        if atBottom {
            table.setContentOffset(CGPoint(x:0,y:max(0,table.contentSize.height-h)),animated:false)
        }
    }
    func tableView(_ tableView:UITableView,numberOfRowsInSection section:Int) -> Int { layouts.count }
    func tableView(_ tableView:UITableView,heightForRowAt indexPath:IndexPath) -> CGFloat {
        HistoryCell.height(entries[indexPath.row],layouts[indexPath.row])
    }
    func tableView(_ tableView:UITableView,cellForRowAt indexPath:IndexPath) -> UITableViewCell {
        let cell = tableView.dequeueReusableCell(withIdentifier:"line",for:indexPath) as! HistoryCell
        cell.bind(entries[indexPath.row],layouts[indexPath.row],self)
        return cell
    }
    func syncReplay(_ replay:Row) {
        let row = replay.rows("clips").first.map { Int($0.num("row",-1)) }
        stopKey = row == nil ? nil : replay.str("generation")+" "+replay.str("id")
        guard replayRow != row else { return }
        replayRow = row
        for case let cell as HistoryCell in table.visibleCells { cell.updatePlayback() }
    }
    fileprivate func playing(_ entry:HistoryEntry) -> Bool {
        guard let replayRow else { return false }
        return (entry.start..<entry.start+entry.count).contains(replayRow)
    }
    fileprivate func play(_ entry:HistoryEntry) {
        guard let player,!restoring,player.scene.str("scene")=="history" else { return }
        if playing(entry),let stopKey { player.command("historyReplayStop",stopKey) }
        else { player.command("historyReplay",entry.payload(player.scene.str("historyRevision"))) }
    }
    fileprivate func confirmRewind(_ entry:HistoryEntry) {
        guard let player,entry.rewindable,!restoring else { return }
        let prompt = UIAlertController(title:tr("history_rewind"),message:tr("history_rewind_confirm"),preferredStyle:.alert)
        prompt.addAction(UIAlertAction(title:tr("cancel"),style:.cancel))
        prompt.addAction(UIAlertAction(title:tr("history_rewind"),style:.default) { [weak self] _ in
            self?.restore(entry)
        })
        player.present(prompt,animated:true)
    }
    private func restore(_ entry:HistoryEntry) {
        guard let player,player.panel === self,player.scene.str("scene")=="history",!restoring else { return }
        restoring = true
        if let stopKey { player.command("historyReplayStop",stopKey) }
        let cover = UIView(frame:bounds)
        cover.autoresizingMask = [.flexibleWidth,.flexibleHeight]
        cover.backgroundColor = UIColor.black.withAlphaComponent(0.8)
        let spinner = UIActivityIndicatorView(style:.large)
        spinner.color = .white
        spinner.startAnimating()
        let status = player.label(tr("history_rewind_busy"),20)
        status.numberOfLines = 1
        status.textAlignment = .center
        status.adjustsFontSizeToFitWidth = true
        let stack = UIStackView(arrangedSubviews:[spinner,status])
        stack.axis = .vertical
        stack.alignment = .center
        stack.spacing = 18
        stack.translatesAutoresizingMaskIntoConstraints = false
        cover.addSubview(stack)
        addSubview(cover)
        NSLayoutConstraint.activate([stack.widthAnchor.constraint(equalTo:cover.widthAnchor,multiplier:0.9),
                                     status.widthAnchor.constraint(equalTo:stack.widthAnchor),
                                     stack.centerXAnchor.constraint(equalTo:cover.centerXAnchor),
                                     stack.centerYAnchor.constraint(equalTo:cover.centerYAnchor)])
        let engine = player.engine, key = entry.payload(player.scene.str("historyRevision"))
        DispatchQueue.global(qos:.userInitiated).async { [weak self,weak player] in
            let result = engine.send("historyRewind",key)
            DispatchQueue.main.async { [weak self,weak player] in
                guard let self,let player,player.panel === self else { return }
                self.restoring = false
                cover.removeFromSuperview()
                player.receive(result,command:"historyRewind")
                if player.scene.str("scene") != "history" { player.closePanel() }
            }
        }
    }
}
