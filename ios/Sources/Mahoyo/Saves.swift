import UIKit
import UniformTypeIdentifiers
import CryptoKit
import Engine
import zlib

private let manifest = "mahoyo-saves.json"
private let common = ["shared.whp","seen-images.whp","trophies.whp"]
private let badArchive = Failure("Invalid Mahoyo save archive")
private extension Data {
    mutating func add<T:FixedWidthInteger>(_ value:T) {
        Swift.withUnsafeBytes(of:value.littleEndian) { append(contentsOf:$0) }
    }
    func word(_ p:Int, _ size:Int = 4) throws -> Int {
        guard p>=0,p+size<=count else { throw badArchive }
        var n = 0
        for i in 0..<size { n |= Int(self[p+i]) << (8*i) }
        return n
    }
    var digest:String { SHA256.hash(data:self).map { String(format:"%02x",$0) }.joined() }
    var crc:UInt32 { withUnsafeBytes { UInt32(crc32(0,$0.bindMemory(to:UInt8.self).baseAddress,UInt32(count))) } }
    func expanded(_ length:Int) throws -> Data {
        var s = z_stream()
        guard inflateInit2_(&s,-15,ZLIB_VERSION,Int32(MemoryLayout<z_stream>.size)) == Z_OK else { throw badArchive }
        defer { inflateEnd(&s) }
        var out = Data(count:length)
        let code = withUnsafeBytes { src in
            out.withUnsafeMutableBytes { dst -> Int32 in
                s.next_in = UnsafeMutablePointer(mutating:src.bindMemory(to:UInt8.self).baseAddress)
                s.next_out = dst.bindMemory(to:UInt8.self).baseAddress
                s.avail_in = UInt32(count)
                s.avail_out = UInt32(length)
                return inflate(&s,Z_FINISH)
            }
        }
        guard code == Z_STREAM_END, s.total_out == length, s.total_in == count else { throw badArchive }
        return out
    }
}

private enum Backup {
    static let allowed:Set<String> = Set(common.map { "saves/"+$0 } +
        ManualSlots.all.flatMap { ["saves/slot\($0).whs","thumbnails/slot\($0).thumb"] } + [manifest])
    static func write() throws -> URL {
        var payload:[String:Data] = [:], rows:[Row] = []
        let when = Int64(Date().timeIntervalSince1970*1000)
        for name in common + ManualSlots.all.map({ "slot\($0).whs" }) {
            let url = slotsURL.appendingPathComponent(name)
            if !files.fileExists(atPath:url.path) { continue }
            let d = try Data(contentsOf:url)
            payload["saves/"+name] = d
            let jpg = url.deletingPathExtension().appendingPathExtension("jpg")
            if name.hasSuffix(".whs"), let image = try? Data(contentsOf:jpg), image.count <= 1024*1024 {
                let info = try JSONSerialization.data(withJSONObject:["size":d.count,"sha256":d.digest,"modified":when])
                var thumb = Data("WHT1".utf8)
                thumb.add(UInt32(info.count).bigEndian)
                thumb.append(info)
                thumb.add(UInt32(image.count).bigEndian)
                thumb.append(image)
                payload["thumbnails/"+name.replacingOccurrences(of:".whs",with:".thumb")] = thumb
            }
        }
        guard !payload.isEmpty else { throw Failure(tr("no_saved_game")) }
        for (name,data) in payload {
            rows.append(["name":name,"size":data.count,"sha256":data.digest,"modified":when])
        }
        let version = Bundle.main.object(forInfoDictionaryKey:"CFBundleShortVersionString") as? String ?? ""
        payload[manifest] = try JSONSerialization.data(withJSONObject:["application":"org.mahoyo.port.unofficial","schema":1,"version":version,"files":rows])
        var zip = Data(), directory = Data()
        for name in [manifest]+payload.keys.filter({$0 != manifest}).sorted() {
            guard let d = payload[name] else { continue }
            let off = UInt32(zip.count), bytes = Data(name.utf8)
            var record = Data()
            [20,0,0,0,33].forEach { record.add(UInt16($0)) }
            record.add(d.crc); record.add(UInt32(d.count)); record.add(UInt32(d.count))
            record.add(UInt16(bytes.count)); record.add(UInt16(0))
            zip.add(UInt32(0x04034b50)); zip.append(record); zip.append(bytes); zip.append(d)
            directory.add(UInt32(0x02014b50)); directory.add(UInt16(20)); directory.append(record)
            directory.append(Data(count:10)); directory.add(off); directory.append(bytes)
        }
        let offset = UInt32(zip.count)
        zip.append(directory)
        zip.add(UInt32(0x06054b50)); zip.add(UInt32(0))
        zip.add(UInt16(payload.count)); zip.add(UInt16(payload.count))
        zip.add(UInt32(directory.count)); zip.add(offset); zip.add(UInt16(0))
        let url = files.temporaryDirectory.appendingPathComponent("Mahoyo-\(when).zip")
        try zip.write(to:url,options:.atomic)
        return url
    }
    static func read(_ url:URL) throws -> [String:Data] {
        let access = url.startAccessingSecurityScopedResource()
        defer { if access { url.stopAccessingSecurityScopedResource() } }
        guard let length = try url.resourceValues(forKeys:[.fileSizeKey]).fileSize, length>=22, length<=800<<20 else { throw badArchive }
        let d = try Data(contentsOf:url,options:.mappedIfSafe)
        let end = d.count-22
        guard try d.word(end)==0x06054b50 else { throw badArchive }
        let count = try d.word(end+10,2)
        var p = try d.word(end+16), result:[String:Data] = [:], total = 0
        guard count<=allowed.count else { throw badArchive }
        for _ in 0..<count {
            guard try d.word(p)==0x02014b50 else { throw badArchive }
            let method = try d.word(p+10,2), size = try d.word(p+24), packed = try d.word(p+20)
            let nl = try d.word(p+28,2), at = try d.word(p+42)
            guard p+46+nl<=end, let name = String(data:d.subdata(in:p+46..<p+46+nl),encoding:.utf8),
                  allowed.contains(name), result[name]==nil, size>0, size <= (name==manifest ? 65536 : name.hasSuffix(".whs") ? 64<<20 : (1<<20)+4108),
                  try d.word(at)==0x04034b50, try d.word(at+8,2)==method, method==0 || method==8 else { throw badArchive }
            let start = try at+30+d.word(at+26,2)+d.word(at+28,2)
            total += size
            guard start+packed<=end, total<=800<<20 else { throw badArchive }
            let compressed = d.subdata(in:start..<start+packed)
            let bytes = try method==0 ? compressed : compressed.expanded(size)
            guard bytes.count==size, try d.word(p+16)==Int(bytes.crc) else { throw badArchive }
            result[name] = bytes
            p += try 46+nl+d.word(p+30,2)+d.word(p+32,2)
        }
        guard let json = result.removeValue(forKey:manifest), let info = try JSONSerialization.jsonObject(with:json) as? Row,
              info.str("application")=="org.mahoyo.port.unofficial", info.num("schema")==1,
              !result.isEmpty, info.rows("files").count == result.count else { throw badArchive }
        var pending = Set(result.keys)
        for item in info.rows("files") {
            let name = item.str("name")
            guard pending.remove(name) != nil, let bytes = result[name], CGFloat(bytes.count) == item.num("size",-1), bytes.digest == item.str("sha256") else { throw badArchive }
        }
        return result
    }
    static func plan(_ entries:[String:Data]) -> [Int:Int] {
        let incoming = ManualSlots.all.filter { entries["saves/slot\($0).whs"] != nil }
        var free = Set(ManualSlots.all.filter { !files.fileExists(atPath:slotsURL.appendingPathComponent("slot\($0).whs").path) })
        var map = [Int:Int]()
        for n in incoming where free.remove(n) != nil { map[n] = n }
        for n in incoming where map[n] == nil {
            let order = (0..<ManualSlots.count).map { (n-1+$0)%ManualSlots.count+1 }
            if let next = order.first(where:free.contains) ?? order.first(where:{ !map.values.contains($0) }) {
                map[n] = next; free.remove(next)
            }
        }
        return map
    }
    static func install(_ entries:[String:Data],_ map:[Int:Int]) throws {
        let temporary = gameRoot.appendingPathComponent(".saves-"+UUID().uuidString)
        defer { try? files.removeItem(at:temporary) }
        try files.createDirectory(at:slotsURL,withIntermediateDirectories:true)
        try files.copyItem(at:slotsURL,to:temporary)
        for (source,dest) in map {
            let saveURL = temporary.appendingPathComponent("slot\(dest).whs")
            let photo = temporary.appendingPathComponent("slot\(dest).jpg")
            guard let data = entries["saves/slot\(source).whs"] else { throw badArchive }
            try data.write(to:saveURL,options:.atomic)
            guard mh_validate_save(saveURL.path) == 1 else { throw badArchive }
            if files.fileExists(atPath:photo.path) { try files.removeItem(at:photo) }
            if let thumb = entries["thumbnails/slot\(source).thumb"] {
                let n = Int(UInt32(try thumb.word(4)).bigEndian)
                guard thumb.prefix(4)==Data("WHT1".utf8), n<=4096, n+12<=thumb.count,
                      let row = try JSONSerialization.jsonObject(with:thumb.subdata(in:8..<8+n)) as? Row,
                      row.str("sha256")==data.digest, try UInt32(thumb.word(8+n)).bigEndian==thumb.count-n-12 else { throw badArchive }
                try thumb.suffix(from:n+12).write(to:photo)
            }
        }
        for (i,name) in common.enumerated() {
            guard let d = entries["saves/"+name] else { continue }
            let target = temporary.appendingPathComponent(name)
            try d.write(to:target,options:.atomic)
            guard mh_merge_progress(slotsURL.appendingPathComponent(name).path,target.path,Int32(i))==1 else { throw badArchive }
        }
        _ = try files.replaceItemAt(slotsURL,withItemAt:temporary)
    }
}

extension Player: UIDocumentPickerDelegate {
    func exportSaves() {
        guard engine.send("backupPrepare").str("notice")=="Save backup ready." else { message(tr("save_zip_failed")); return }
        do { present(UIDocumentPickerViewController(forExporting:[try Backup.write()],asCopy:true),animated:true) }
        catch { message(error.localizedDescription) }
    }
    func importSaves() {
        let picker = UIDocumentPickerViewController(forOpeningContentTypes:[.zip],asCopy:false)
        picker.delegate = self
        present(picker,animated:true)
    }
    func documentPicker(_ controller:UIDocumentPickerViewController,didPickDocumentsAt urls:[URL]) {
        guard let url = urls.first, engine.send("backupPrepare").str("notice")=="Save backup ready." else { return }
        do {
            let data = try Backup.read(url), map = Backup.plan(data)
            let overwritten = map.values.filter { files.fileExists(atPath:slotsURL.appendingPathComponent("slot\($0).whs").path) }.sorted()
            let apply = {
                do {
                    try Backup.install(data,map)
                    self.command("progressImport")
                    self.slots(self.panelID=="save")
                    self.message(tr("save_zip_imported").replacingOccurrences(of:"%d",with:String(map.count)))
                } catch { self.message(error.localizedDescription) }
            }
            if overwritten.isEmpty { apply() }
            else { confirm(tr("save_zip_overwrite_title")+"  "+overwritten.map(String.init).joined(separator:", "),apply) }
        } catch { message(error.localizedDescription) }
    }
}
