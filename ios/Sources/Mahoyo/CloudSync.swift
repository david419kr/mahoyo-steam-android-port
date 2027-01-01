import Foundation
import UIKit
import CryptoKit
import Security
import Engine

private func prepareTransfer(_ context:UnsafeMutableRawPointer?) -> Int32 {
    guard let context else { return 0 }
    let job = Unmanaged<CloudSync>.fromOpaque(context).takeUnretainedValue()
    do { try job.prepare(); return 1 }
    catch { return 0 }
}

final class CloudSync {
    weak var player:Player?
    let manual:Bool
    private let owner = CloudSession.owner
    private let clientID = CloudSession.clientID
    private let locale = language
    private let directory = files.urls(for:.applicationSupportDirectory,in:.userDomainMask)[0]
        .appendingPathComponent("SteamCloud",isDirectory:true)
    private var work:URL { directory.appendingPathComponent("transfer") }
    private var local:URL { work.appendingPathComponent("local") }
    private var incoming:URL { work.appendingPathComponent("incoming") }
    private var outgoing:URL { work.appendingPathComponent("outgoing") }
    private var journal:URL { local.appendingPathComponent(".pairing-\(owner).json") }
    private var shield:UIView?
    var applying:Bool { shield != nil }
    private var pushed = 0, pulled = 0
    private var unsupported = [Int]()
    private var conflicts = [Int]()
    private var progressChanged = false
    private var publish = false
    private var isCurrent:Bool { CloudSession.enabled && owner == CloudSession.owner }

    init(_ player:Player,manual:Bool) { self.player = player; self.manual = manual }

    func start() {
        DispatchQueue.global(qos:.utility).async {
            var code:Int32 = 26
            do {
                guard let token = CloudSession.read(), self.owner != 0 else {
                    self.finished(prefs.integer(forKey:"cloudKeychainStatus") == Int(errSecItemNotFound) ? 16 : 15);return
                }
                try files.createDirectory(at:self.directory,withIntermediateDirectories:true)
                if files.fileExists(atPath:self.work.path) { try files.removeItem(at:self.work) }
                try files.createDirectory(at:self.work,withIntermediateDirectories:false)
                let context = Unmanaged.passUnretained(self).toOpaque()
                code = token.withUnsafeBytes {
                    mh_cloud_exchange(self.work.path,self.owner,self.clientID,
                                      $0.bindMemory(to:UInt8.self).baseAddress,$0.count,context,prepareTransfer)
                }
                if code == 0 && self.isCurrent && self.publish {
                    // The game is paused only after remote reads. Never publish a
                    // partial conversion or an unconfirmed upload.
                    let backup = self.directory.appendingPathComponent("previous-\(self.owner)")
                    if files.fileExists(atPath:backup.path) { try files.removeItem(at:backup) }
                    try files.copyItem(at:slotsURL,to:backup)
                    _ = try files.replaceItemAt(slotsURL,withItemAt:self.local)
                }
            } catch { code = 26 }
            try? files.removeItem(at:self.work)
            self.finished(code)
        }
    }
    private func acquire() -> Bool {
        guard let p = player, isCurrent, !p.suspended, p.presentedViewController == nil,
              p.view.window != nil, p.help == nil, p.opening.page == nil, p.closing.page == nil,
              ["","save","load","settings"].contains(p.panelID), !p.held else { return false }
        let cover = UIView(frame:p.view.bounds)
        cover.autoresizingMask = [.flexibleWidth,.flexibleHeight]
        cover.backgroundColor = UIColor.black.withAlphaComponent(0.45)
        let spinner = UIActivityIndicatorView(style:.large)
        spinner.color = .white
        spinner.center = CGPoint(x:cover.bounds.midX,y:cover.bounds.midY)
        spinner.autoresizingMask = [.flexibleTopMargin,.flexibleBottomMargin,.flexibleLeftMargin,.flexibleRightMargin]
        spinner.startAnimating()
        cover.addSubview(spinner)
        p.view.addSubview(cover)
        shield = cover
        p.tick?.cancel()
        p.sound.pause(true)
        _ = p.engine.send("pause")
        return p.engine.send("backupPrepare").str("notice") == "Save backup ready."
    }
    private func finished(_ code:Int32) {
        DispatchQueue.main.async {
            guard let p = self.player else { return }
            p.cloudJob = nil
            defer { p.finishPendingQuit() }
            p.cloudButton.isEnabled = true
            var rc = code
            if let shield = self.shield {
                if code == 0 && self.publish {
                    if p.engine.send("progressImport").str("notice") != "Imported progress refreshed." { rc = 26 }
                    if p.panelID == "save" || p.panelID == "load" { p.slots(p.panelID == "save") }
                }
                shield.removeFromSuperview()
                self.shield = nil
                if !p.suspended && p.panel == nil { p.command("resume"); p.sound.pause(false) }
            }
            guard self.isCurrent else { return }
            prefs.set(Int(rc),forKey:"cloudLastResult")
            if rc == 5 || rc == 14 || rc == 16 {
                prefs.set(true,forKey:"cloudLoginNeeded")
                p.refreshCloudControls()
                p.message(tr(rc==14 ? "cloud_account_mismatch":"cloud_auth_required"))
            } else if rc == 15 {
                if self.manual { p.message(tr("cloud_keychain_error")) }
            } else if rc != 0 {
                if self.manual { p.message(tr(rc==2 || rc==20 ? "cloud_offline":"cloud_failed")) }
            } else if let n = self.conflicts.first {
                p.message(String(format:tr("cloud_conflict"),n))
            } else if let n = self.unsupported.first {
                p.message(String(format:tr("cloud_unsupported"),n))
            } else if self.pushed+self.pulled>0 {
                p.message(String(format:tr("cloud_synced"),self.pulled,self.pushed))
            } else if self.manual || self.progressChanged {
                p.message(tr(self.progressChanged ? "cloud_progress_synced":"cloud_current"))
            }
            if p.cloudAgain && rc==0 && self.isCurrent && !p.suspended {
                p.cloudAgain = false
                p.syncCloud(manual:false)
            }
        }
    }

    private func remoteName(_ index:Int)->String { String(format:"WitchOnTheHolyNight%03d.sud",index) }
    private func file(_ index:Int,_ ext:String="whs")->URL { local.appendingPathComponent("slot\(index+1).\(ext)") }
    private func hash(_ url:URL)throws -> String? {
        guard files.fileExists(atPath:url.path) else { return nil }
        let values = try url.resourceValues(forKeys:[.fileSizeKey,.isRegularFileKey,.isSymbolicLinkKey])
        guard values.isRegularFile==true,values.isSymbolicLink != true,let size=values.fileSize,size>0,size<=64<<20 else { throw Failure("File") }
        let data = try Data(contentsOf:url,options:.mappedIfSafe)
        return SHA256.hash(data:data).map { String(format:"%02x",$0) }.joined()
    }
    private func time(_ index:Int) throws -> Int64 {
        guard let date = try file(index).resourceValues(forKeys:[.contentModificationDateKey]).contentModificationDate else { throw Failure("Timestamp") }
        return Int64((date.timeIntervalSince1970*1000).rounded())
    }
    private func json(_ p:UnsafePointer<CChar>?) throws -> Row {
        guard let p, let obj = try JSONSerialization.jsonObject(with:Data(bytes:p,count:strlen(p))) as? Row else { throw Failure("Checkpoint") }
        return obj
    }
    private func checkpoint(_ cmd:String,_ arg:String) throws -> Row {
        let result = try json(mh_checkpoint(engineRoot.path,local.path,locale,cmd,arg))
        guard result.flag("ok") else { throw Failure("Unsupported checkpoint") }
        return result
    }
    private func stage(_ i:Int,_ input:URL) throws {
        let info = try json(mh_slot_info(input.path))
        let leaf = UUID().uuidString+".whs"
        let candidate = local.appendingPathComponent("steam-import-"+leaf)
        defer { try? files.removeItem(at:candidate) }
        let args = [info.str("module"),info.str("text"),info.str("pc"),leaf].joined(separator:" ")+info.str("context")
        let result = try checkpoint("steamImport",args)
        guard result.num("modulePc")==info.num("pc"),result.num("section")==info.num("section"),
              result.num("textId")==info.num("text"),result.num("page")==info.num("page"),
              mh_validate_save(candidate.path)==1 else { throw Failure("Mismatch") }
        let date = Date(timeIntervalSince1970:Double(info.num("millis"))/1000)
        let photo = try Self.photo(input)
        try photo.write(to:file(i,"jpg"),options:.atomic)
        try files.setAttributes([.modificationDate:date],ofItemAtPath:candidate.path)
        if files.fileExists(atPath:file(i).path) { _ = try files.replaceItemAt(file(i),withItemAt:candidate,backupItemName:nil,options:.usingNewMetadataOnly) }
        else { try files.moveItem(at:candidate,to:file(i)) }
    }
    private func export(_ i:Int,_ output:URL) throws {
        let pos = try checkpoint("steamInspect",String(i+1))
        let date = try time(i)
        let bgr = Self.pixels(file(i,"jpg"))
        let ok = bgr.withUnsafeBytes {
            mh_slot_export(file(i).path,output.path,pos.str("module"),Int32(pos.num("modulePc")),
                Int32(pos.num("textId")),Int32(pos.num("section")),Int32(pos.num("page")),date,
                $0.bindMemory(to:UInt8.self).baseAddress)
        }
        guard ok == 1 else { throw Failure("Unsupported save") }
    }
    fileprivate func prepare() throws {
        guard DispatchQueue.main.sync(execute:{ self.acquire() }) else { throw Failure("Busy") }
        try files.createDirectory(at:slotsURL,withIntermediateDirectories:true)
        try files.copyItem(at:slotsURL,to:local)
        let indices = 0..<CloudPlan.count
        let a = try indices.map { try hash(file($0)) }
        let b = try indices.map { try hash(incoming.appendingPathComponent(remoteName($0))) }
        var old = CloudPlan.initial
        if files.fileExists(atPath:journal.path) {
            let saved = try JSONDecoder().decode([CloudPair].self,from:Data(contentsOf:journal))
            guard let expanded = CloudPlan.expanded(saved) else { throw Failure("Invalid pairing") }
            old = expanded
            if saved.count != old.count { publish = true }
        }
        // On reinstall, only join copies when both timestamp and full VM match.
        for j in indices where old[j].localHash==nil && old[j].remoteHash==nil && b[old[j].remote] != nil {
            let index = old[j].remote
            let pc = incoming.appendingPathComponent(remoteName(index))
            guard let stamp = (try? json(mh_slot_info(pc.path)))?["millis"] as? NSNumber else { continue }
            for i in indices where old[i].localHash==nil && old[i].remoteHash==nil && a[i] != nil {
                let millis = try time(i)
                if millis == stamp.int64Value && mh_slot_matches(file(i).path,pc.path,millis)==1 {
                    old.swapAt(i,j)
                    old[i].localHash = a[i]; old[i].remoteHash = b[index]
                    publish = true
                    break
                }
            }
        }
        guard var plan = CloudPlan(pairs:old,local:a,remote:b) else { throw Failure("Invalid pairing") }
        for i in indices {
            guard isCurrent else { throw Failure("Cancelled") }
            let j = plan.pairs[i].remote
            let name = remoteName(j)
            switch plan.actions[i] {
            case .none: continue
            case .conflict: conflicts.append(i+1);continue
            case .pull:
                do {
                    try stage(i,incoming.appendingPathComponent(name))
                    plan.pairs[i].localHash = try hash(file(i))
                    plan.pairs[i].remoteHash = b[j]
                    pulled += 1
                } catch is Failure {
                    unsupported.append(i+1)
                }
            case .push:
                let target = outgoing.appendingPathComponent(name)
                do {
                    try export(i,target)
                    plan.pairs[i].localHash = a[i]
                    plan.pairs[i].remoteHash = try hash(target)
                    pushed += 1
                } catch is Failure {
                    if files.fileExists(atPath:target.path) { try files.removeItem(at:target) }
                    unsupported.append(i+1)
                }
            }
        }
        let database = incoming.appendingPathComponent("Witch.gdb")
        if files.fileExists(atPath:database.path) {
            let before = try ["shared.whp","seen-images.whp"].map { try hash(local.appendingPathComponent($0)) }
            guard mh_cloud_progress(database.path,local.path,outgoing.path)==1 else { throw Failure("Unsupported progress") }
            let after = try ["shared.whp","seen-images.whp"].map { try hash(local.appendingPathComponent($0)) }
            progressChanged = before != after || files.fileExists(atPath:outgoing.appendingPathComponent("Witch.gdb").path)
        }
        publish = publish || pulled+pushed>0 || progressChanged || plan.pairs.map(\.remote) != old.map(\.remote)
        if publish {
            try JSONEncoder().encode(plan.pairs).write(to:journal,options:.atomic)
            // Snapshot the server version before authorizing any replacement.
            let backup = directory.appendingPathComponent("remote-\(owner)")
            let staged = work.appendingPathComponent("originals")
            try files.copyItem(at:incoming,to:staged)
            if files.fileExists(atPath:backup.path) {
                _ = try files.replaceItemAt(backup,withItemAt:staged)
            } else { try files.moveItem(at:staged,to:backup) }
        }
    }

    private static func pixels(_ url:URL) -> Data {
        var result = Data(count:248*140*3)
        guard let cg = UIImage(contentsOfFile:url.path)?.cgImage,
              let ctx = CGContext(data:nil,width:248,height:140,bitsPerComponent:8,bytesPerRow:248*4,
                space:CGColorSpaceCreateDeviceRGB(),bitmapInfo:CGImageAlphaInfo.premultipliedLast.rawValue) else { return result }
        ctx.draw(cg,in:CGRect(x:0,y:0,width:248,height:140))
        guard let data = ctx.data?.assumingMemoryBound(to:UInt8.self) else { return result }
        for i in 0..<248*140 {
            for j in 0..<3 { result[i*3+j] = data[i*4+2-j] }
        }
        return result
    }
    private static func photo(_ input:URL) throws -> Data {
        let d = try Data(contentsOf:input,options:.mappedIfSafe)
        guard d.count>=512+248*140*3 else { throw Failure("Thumbnail") }
        var rgba = Data(repeating:255,count:248*140*4)
        for i in 0..<248*140 {
            for j in 0..<3 { rgba[i*4+j] = d[512+i*3+2-j] }
        }
        guard let provider=CGDataProvider(data:rgba as CFData),
              let image=CGImage(width:248,height:140,bitsPerComponent:8,bitsPerPixel:32,bytesPerRow:248*4,
                space:CGColorSpaceCreateDeviceRGB(),bitmapInfo:CGBitmapInfo(rawValue:CGImageAlphaInfo.last.rawValue),
                provider:provider,decode:nil,shouldInterpolate:true,intent:.defaultIntent),
              let jpg=UIImage(cgImage:image).jpegData(compressionQuality:0.88) else { throw Failure("Thumbnail") }
        return jpg
    }
}
