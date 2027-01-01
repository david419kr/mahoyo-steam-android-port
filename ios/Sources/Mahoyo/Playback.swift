import AVFoundation
import UIKit
import Engine

final class Playback {
    private let store:MediaStore
    private let mixer = AVAudioEngine()
    private var channels = [String:AVAudioPlayerNode]()
    private var ids = [String:String]()
    private var values = [String:Row]()
    private var event:((String,String)->Void)?
    private let queue = DispatchQueue(label:"media.decode",qos:.userInitiated)
    private var paused = false
    private var video:AVPlayer?
    private let layer = AVPlayerLayer()
    private var movieID = ""
    private var serial = "0"
    private var movieObserver:NSObjectProtocol?
    private var timeToken:Any?
    private var ready:NSKeyValueObservation?
    private var replayKey = ""
    private var replayQueue = [Row]()
    init(_ media:MediaStore) { store = media }
    func attach(_ surface:UIView, event:@escaping (String,String)->Void) {
        self.event = event
        layer.videoGravity = .resizeAspect
        surface.layer.addSublayer(layer)
        try? AVAudioSession.sharedInstance().setCategory(.ambient,mode:.default)
    }
    deinit { stopMovie(); mixer.stop() }
    func pause(_ flag:Bool) {
        paused = flag
        for (key,node) in channels where key != "history" {
            if flag { node.pause() } else if mixer.isRunning { node.play() }
        }
        if flag { video?.pause() } else { video?.play() }
    }
    func update(_ scene:Row) {
        var active = Set<String>()
        for a in scene.rows("audio") where !a.str("path").isEmpty {
            let channel = a.str("channel")
            active.insert(channel)
            values[channel] = a
            if ids[channel] != a.str("id") { play(a,channel) }
            applyGain(channel)
        }
        for channel in Array(ids.keys) where !active.contains(channel) && channel != "history" { stop(channel) }
        let replay = scene.row("historyReplay")
        let key = replay.str("generation")+" "+replay.str("id")
        if replayKey != key {
            replayKey = key
            stop("history")
            replayQueue = replay.rows("clips")
            if !replayQueue.isEmpty { nextReplay() }
        }
        movie(scene.row("movie"))
    }
    private func nextReplay() {
        guard !replayQueue.isEmpty else { event?("historyReplayEnded",replayKey); return }
        var a = replayQueue.removeFirst()
        a["id"] = UUID().uuidString
        a["volume"] = Double(a.num("rowVolumePercent",100)*a.num("actorGainPercent",100)/10000)
        values["history"] = a
        play(a,"history")
    }
    private func stop(_ key:String) {
        ids[key] = nil
        if let node = channels.removeValue(forKey:key) { node.stop(); mixer.detach(node) }
    }
    private func applyGain(_ key:String) {
        guard let node = channels[key], let a = values[key] else { return }
        let category = key == "bgm" ? "music" : key.hasPrefix("voice") || key == "history" ? "voice" : "sound_effects"
        node.volume = Float(a.num("volume",1)*setting(category,100)/100)
        let q = Float(a.num("pan",64)-64)/64
        node.pan = min(1,max(-1,q))
    }
    private func play(_ row:Row,_ key:String) {
        stop(key)
        let id = row.str("id")
        ids[key] = id
        queue.async { [weak self] in
            guard let self else { return }
            let data = try? self.store.audio(row.str("path"))
            let buffers = data.flatMap { Self.decode($0,row.row("loopRegion")) }
            DispatchQueue.main.async { [weak self] in
                guard let self, self.ids[key] == id else { return }
                guard let buffers, let format = buffers.first?.format else { self.finish(key,id); return }
                let node = AVAudioPlayerNode()
                self.channels[key] = node
                self.mixer.attach(node)
                self.mixer.connect(node,to:self.mixer.mainMixerNode,format:format)
                self.applyGain(key)
                if !self.mixer.isRunning {
                    do { try self.mixer.start() } catch { self.finish(key,id); return }
                }
                if row.flag("loop") {
                    for (i,b) in buffers.enumerated() {
                        node.scheduleBuffer(b,at:nil,options:i == buffers.count-1 ? .loops : [])
                    }
                } else {
                    node.scheduleBuffer(buffers[0],completionCallbackType:.dataPlayedBack) { [weak self] _ in
                        DispatchQueue.main.async { self?.finish(key,id) }
                    }
                }
                if !self.paused || key == "history" { node.play() }
            }
        }
    }
    private func finish(_ key:String,_ id:String) {
        guard ids[key] == id else { return }
        stop(key)
        if key == "history" { nextReplay() }
        else if values[key]?.flag("loop") == true { ids[key] = id }
        else { event?("audioEnded",key+" "+id) }
    }
    private static func decode(_ d:Data,_ loop:Row) -> [AVAudioPCMBuffer]? {
        var rate:Int32 = 0, count:Int32 = 0, frames:Int32 = 0
        guard let samples = d.withUnsafeBytes({ mh_decode_audio($0.bindMemory(to:UInt8.self).baseAddress,d.count,&rate,&count,&frames) }) else { return nil }
        defer { free(samples) }
        guard let format = AVAudioFormat(standardFormatWithSampleRate:Double(rate),channels:UInt32(count)) else { return nil }
        let end = min(Int(frames),Int(loop.num("endFrame",CGFloat(frames))))
        let start = Int(loop.num("startFrame"))
        guard start>=0, end>start else { return nil }
        var buffers:[AVAudioPCMBuffer] = []
        for range in [0..<start,start..<end] where !range.isEmpty {
            guard let buf = AVAudioPCMBuffer(pcmFormat:format,frameCapacity:UInt32(range.count)),
                  let channels = buf.floatChannelData else { return nil }
            buf.frameLength = buf.frameCapacity
            for channel in 0..<Int(count) {
                let ptr = channels[channel]
                for i in range { ptr[i-range.lowerBound] = Float(samples[i*Int(count)+channel])/32768 }
            }
            buffers.append(buf)
        }
        return buffers
    }
    private func stopMovie() {
        ready = nil
        if let t = timeToken { video?.removeTimeObserver(t) }
        if let o = movieObserver { NotificationCenter.default.removeObserver(o) }
        movieObserver = nil
        timeToken = nil
        video?.pause()
        video = nil
        layer.player = nil
        movieID = ""
        serial = "0"
    }
    func layout(_ frame:CGRect) {
        if layer.frame == frame { return }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        layer.frame = frame
        CATransaction.commit()
    }
    private func movie(_ m:Row) {
        let id = m.str("id")
        if id != movieID {
            stopMovie()
            guard !id.isEmpty else { return }
            movieID = id
            queue.async { [weak self] in
                guard let self else { return }
                let url = try? self.store.movie(m.str("path"))
                DispatchQueue.main.async { [weak self] in
                    guard let self, self.movieID == id else { return }
                    guard let url else { self.event?("movieSkip",id); return }
                    let item = AVPlayerItem(url:url)
                    let player = AVPlayer(playerItem:item)
                    self.video = player
                    self.layer.player = player
                    player.volume = Float(m.num("volume",0.4))
                    self.ready = item.observe(\.status,options:[.initial,.new]) { [weak self] item,_ in
                        DispatchQueue.main.async {
                            guard let self, self.movieID == id else { return }
                            if item.status == .failed { self.event?("movieSkip",id); return }
                            guard item.status == .readyToPlay, item.duration.seconds.isFinite else { return }
                            self.ready = nil
                            self.event?("moviePrepared",id+" "+String(max(1,Int(item.duration.seconds*1000))))
                        }
                    }
                    self.movieObserver = NotificationCenter.default.addObserver(forName:.AVPlayerItemDidPlayToEndTime,object:item,queue:.main) { [weak self] _ in self?.report("movieEnded") }
                    self.timeToken = player.addPeriodicTimeObserver(forInterval:CMTime(value:1,timescale:5),queue:.main) { [weak self] _ in self?.report("moviePosition") }
                }
            }
        } else if let player = video {
            if m.str("seekSerial","0") != serial {
                serial = m.str("seekSerial","0")
                let requested = serial
                player.seek(to:CMTime(value:Int64(m.num("seekToMs")),timescale:1000),toleranceBefore:.zero,toleranceAfter:.zero) { [weak self] done in
                    DispatchQueue.main.async { if done && self?.serial == requested { self?.report("movieSeeked") } }
                }
            }
            if paused || m.flag("paused") { player.pause() } else if player.rate == 0 { player.play() }
        }
    }
    private func report(_ kind:String) {
        guard let player = video, let duration = player.currentItem?.duration.seconds, duration.isFinite, player.currentTime().seconds.isFinite else { return }
        let p = max(0,Int(player.currentTime().seconds*1000))
        event?(kind,"\(movieID) \(p) \(Int(duration*1000)) \(serial)")
    }
}
