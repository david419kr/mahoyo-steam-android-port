import UIKit
import Engine

typealias Row = [String:Any]

extension Dictionary where Key == String, Value == Any {
    func str(_ k: String, _ fallback: String = "") -> String {
        self[k] as? String ?? (self[k] as? NSNumber)?.stringValue ?? fallback
    }
    func num(_ k: String, _ fallback: CGFloat = 0) -> CGFloat {
        (self[k] as? NSNumber).map { CGFloat($0.doubleValue) } ?? fallback
    }
    func flag(_ k: String) -> Bool { self[k] as? Bool ?? false }
    func row(_ k: String) -> Row { self[k] as? Row ?? [:] }
    func rows(_ k: String) -> [Row] { self[k] as? [Row] ?? [] }
    func numbers(_ k: String) -> [CGFloat] { (self[k] as? [NSNumber] ?? []).map { CGFloat($0.doubleValue) } }
    var rect: CGRect { CGRect(x:num("x"), y:num("y"), width:num("w",num("width")), height:num("h",num("height"))) }
}
let files = FileManager.default
let documents = files.urls(for:.documentDirectory, in:.userDomainMask)[0]
let gameRoot = documents.appendingPathComponent("Game", isDirectory:true)
let engineRoot = gameRoot.appendingPathComponent("engine", isDirectory:true)
let slotsURL = gameRoot.appendingPathComponent("savedata", isDirectory:true)
let prefs = UserDefaults.standard
let languages = ["en","ja","ko","zh-Hans","zh-Hant"]
let languageNames = ["English","日本語","한국어","简体中文","繁體中文"]
var language: String {
    let loc = prefs.string(forKey:"language") ?? Locale.preferredLanguages.first ?? "en"
    if loc.hasPrefix("zh") { return loc.contains("Hant") || loc.contains("TW") || loc.contains("HK") ? "zh-Hant" : "zh-Hans" }
    return languages.first { loc.hasPrefix($0) } ?? "en"
}
func resource(_ name:String) -> Row {
    guard let u = Bundle.main.url(forResource:name, withExtension:"json"),
          let d = try? Data(contentsOf:u), let obj = try? JSONSerialization.jsonObject(with:d) as? Row else { return [:] }
    return obj
}
private let strings: [String:[String]] = {
    var out = [String:[String]]()
    for r in resource("ui-text")["messages"] as? [[Any]] ?? [] {
        if let key = r.first as? String, r.count == 7 { out[key] = r.dropFirst(2).compactMap { $0 as? String } }
    }
    return out
}()
func tr(_ key:String) -> String {
    if let row = strings[key], let i = languages.firstIndex(of:language), i < row.count { return row[i] }
    return key
}
struct Failure: LocalizedError {
    let errorDescription:String?
    init(_ text:String) { errorDescription = text }
}

final class Runtime {
    private let handle: UInt64
    init(root:URL) throws {
        handle = woh_create_configured(root.path, "official", language)
        guard handle != 0 else { throw Failure(tr("game_data_error")) }
        let error = send().str("error")
        if !error.isEmpty { throw Failure(error) }
    }
    deinit { woh_destroy(handle) }
    func send(_ type:String = "", _ argument:String = "") -> Row {
        if type == "tick" { woh_wave_clock(handle, UInt64(argument) ?? 0) }
        let ptr = type.isEmpty ? woh_snapshot(handle) : woh_command(handle,type,argument)
        guard let p = ptr, let result = try? JSONSerialization.jsonObject(with:Data(bytes:p,count:strlen(p))) as? Row else {
            return ["error":tr("scene_state_error")]
        }
        return result
    }
}

final class MediaStore {
    struct Slice { let url:URL; let offset:UInt64; let length:Int }
    private var entries = [String:Slice]()
    private var pairs = [String:(String,String)]()
    private(set) var largeImages = [String:CGSize]()
    private let cache = NSCache<NSString,UIImage>()
    private let root:URL
    init(root:URL) throws {
        self.root = root
        let meta = root.appendingPathComponent("engine/meta")
        let index = try String(contentsOf:meta.appendingPathComponent("media.tsv"), encoding:.utf8)
        let archives = Set(resource("steam12-source-profile").rows("archives").map { $0.str("name") })
        for line in index.split(separator:"\n") {
            let col = line.split(separator:" ")
            guard col.count == 4, archives.contains(String(col[1])), let pos = UInt64(col[2]),
                  let n = Int(col[3]), n > 0, n < 2_147_483_648, pos < 2_147_483_648 else { throw Failure("media.tsv") }
            entries[String(col[0])] = Slice(url:root.appendingPathComponent(String(col[1])), offset:pos, length:n)
        }
        let recipes = try String(contentsOf:meta.appendingPathComponent("pairs.tsv"),encoding:.utf8)
        for line in recipes.split(separator:"\n") {
            let c = line.split(separator:" ").map(String.init)
            guard c.count == 3 else { throw Failure("pairs.tsv") }
            pairs[c[0]] = (c[1], c[2])
        }
        let sizes = try String(contentsOf:meta.appendingPathComponent("image-dimensions.tsv"),encoding:.utf8)
        for line in sizes.split(separator:"\n").dropFirst() {
            let c = line.split(separator:"\t")
            guard c.count==3,c[0].hasSuffix(".mzp"),let w = Int(c[1]),let h = Int(c[2]),
                  (1...65535).contains(w),(1...65535).contains(h),w*h>2*1024*1024 else { continue }
            largeImages[String(c[0])] = CGSize(width:w,height:h)
        }
        cache.totalCostLimit = 48 * 1024 * 1024
    }
    private var typeface:DialogueFont?
    func dialogueFont(_ locale:String) -> DialogueFont {
        if let typeface, typeface.map.locale == locale { return typeface }
        let map = (try? GameFont(folder:root.appendingPathComponent("engine/fonts"),locale:locale)) ?? GameFont(fallback:locale)
        let font = DialogueFont(map)
        typeface = font
        return font
    }
    func fontPage(_ name:String) -> CGImage? {
        guard let bytes = try? read(name), let pixels = bytes.withUnsafeBytes({ raw in
            mh_decode_font(raw.bindMemory(to:UInt8.self).baseAddress,bytes.count)
        }) else { return nil }
        let data = Data(bytesNoCopy:pixels,count:1024*512*4,deallocator:.free)
        guard let provider = CGDataProvider(data:data as CFData) else { return nil }
        return CGImage(width:1024,height:512,bitsPerComponent:8,bitsPerPixel:32,bytesPerRow:4096,
                       space:CGColorSpaceCreateDeviceRGB(),
                       bitmapInfo:CGBitmapInfo(rawValue:CGImageAlphaInfo.premultipliedLast.rawValue),
                       provider:provider,decode:nil,shouldInterpolate:true,intent:.defaultIntent)
    }
    func purge() { cache.removeAllObjects(); typeface?.purge() }
    func key(_ name:String) -> String {
        var n = (name.lowercased() as NSString).lastPathComponent
        if n.hasSuffix(".png") || n.hasSuffix(".ogg") { n.removeLast(4) }
        let suffix = ["zh-Hans":"zc","zh-Hant":"zt"][language] ?? language
        if let range = n.range(of:"_(ja|en|ko|zc|zt)(?=[_.])", options:.regularExpression) {
            let candidate = n.replacingCharacters(in:range, with:"_"+suffix)
            if entries[candidate] != nil { return candidate }
        }
        return n
    }
    private func read(_ n:String) throws -> Data {
        guard let item = entries[n], item.length <= 256*1024*1024 else { throw Failure(n) }
        let f = try FileHandle(forReadingFrom:item.url)
        defer { try? f.close() }
        try f.seek(toOffset:item.offset)
        guard let d = try f.read(upToCount:item.length), d.count == item.length else { throw Failure(n) }
        return d
    }
    func audio(_ name:String) throws -> Data { try read(key(name)) }
    func movie(_ name:String) throws -> URL {
        let n = key(name)
        guard let item = entries[n], n.hasSuffix(".mp4") else { throw Failure(n) }
        let dest = files.temporaryDirectory.appendingPathComponent(n)
        if (try? dest.resourceValues(forKeys:[.fileSizeKey]).fileSize) == item.length { return dest }
        let source = try FileHandle(forReadingFrom:item.url)
        defer { try? source.close() }
        try source.seek(toOffset:item.offset)
        try Data().write(to:dest,options:.atomic)
        let target = try FileHandle(forWritingTo:dest)
        defer { try? target.close() }
        var left = item.length
        while left > 0 {
            guard let data = try source.read(upToCount:min(left,1024*1024)), !data.isEmpty else { throw Failure(n) }
            try target.write(contentsOf:data)
            left -= data.count
        }
        return dest
    }
    func catalogImage(_ name:String,cover:Bool) -> UIImage? {
        let n = key(name)
        if !n.hasSuffix(".mzp") { return image(n) }
        let asset = cover ? "th_"+n : n
        guard !cover || entries[asset] != nil else { return image(n,sample:8) }
        let slot = Int32(["ja","en","zh-Hans","zh-Hant","ko"].firstIndex(of:language) ?? 1)
        return image(asset,catalog:slot)
    }
    func image(_ name:String, sample:Int32 = 1,catalog:Int32? = nil) -> UIImage? {
        if name.isEmpty { return nil }
        let n = key(name)
        let cacheKey = "\(n)@\(sample)#\(catalog ?? -1)" as NSString
        if let old = cache.object(forKey:cacheKey) { return old }
        guard let (data,width,height) = pixels(n,sample:sample,catalog:catalog) else { return nil }
        let w = width, h = height
        let cost = data.count
        guard let provider = CGDataProvider(data:data as CFData),
              let cg = CGImage(width:Int(w),height:Int(h),bitsPerComponent:8,bitsPerPixel:32,
                               bytesPerRow:Int(w)*4,space:CGColorSpaceCreateDeviceRGB(),
                               bitmapInfo:CGBitmapInfo(rawValue:CGImageAlphaInfo.last.rawValue),
                               provider:provider,decode:nil,shouldInterpolate:true,intent:.defaultIntent) else { return nil }
        let image = UIImage(cgImage:cg)
        cache.setObject(image, forKey:cacheKey,cost:cost)
        return image
    }

    // The original sheet has a built-in 60% black backdrop. Preserve only
    // the bright ornament, represented in premultiplied RGBA for Core Animation.
    func ornaments() -> (UIImage,UIImage)? {
        guard let (rgba,w,h) = pixels("txtwindow00.mzp"), w == 1920, h == 1080 else { return nil }
        func strip(_ y:Int) -> UIImage? {
            let stride = w*4
            var data = rgba.subdata(in:y*stride..<(y+96)*stride)
            data.withUnsafeMutableBytes { raw in
                let bytes = raw.bindMemory(to:UInt8.self)
                for i in Swift.stride(from:0,to:bytes.count,by:4) {
                    let a = Int(bytes[i+3])
                    for j in 0..<3 { bytes[i+j] = UInt8((Int(bytes[i+j])*a+127)/255) }
                    bytes[i+3] = max(bytes[i],bytes[i+1],bytes[i+2])
                }
            }
            guard let provider = CGDataProvider(data:data as CFData),
                  let cg = CGImage(width:w,height:96,bitsPerComponent:8,bitsPerPixel:32,
                    bytesPerRow:stride,space:CGColorSpaceCreateDeviceRGB(),
                    bitmapInfo:CGBitmapInfo(rawValue:CGImageAlphaInfo.premultipliedLast.rawValue),
                    provider:provider,decode:nil,shouldInterpolate:true,intent:.defaultIntent) else { return nil }
            return UIImage(cgImage:cg)
        }
        guard let top = strip(0), let bottom = strip(984) else { return nil }
        return (top,bottom)
    }

    func pixels(_ n:String, sample:Int32 = 1,catalog:Int32? = nil) -> (Data,Int,Int)? {
        source(n)?.pixels(sample:sample,catalog:catalog)
    }

    func source(_ n:String) -> ImageSource? {
        let (primary,patch) = pairs[n] ?? (n,"-")
        guard let a = try? read(primary), let b = patch == "-" ? Data() : try? read(patch) else { return nil }
        return ImageSource(a:a,b:b)
    }

    struct ImageSource {
        let a:Data,b:Data
        func pixels(sample:Int32=1,catalog:Int32?=nil,region:[UInt32]?=nil) -> (Data,Int,Int)? {
            guard region == nil || region?.count == 4 else { return nil }
            var w:Int32 = 0, h:Int32 = 0
            var owner:UnsafeMutableRawPointer?
            let pixels = a.withUnsafeBytes { (src:UnsafeRawBufferPointer) in
                b.withUnsafeBytes { (over:UnsafeRawBufferPointer) in
                    if let catalog {
                        return mh_decode_catalog(src.bindMemory(to:UInt8.self).baseAddress,a.count,
                            over.bindMemory(to:UInt8.self).baseAddress,b.count,catalog,&w,&h)
                    }
                    return mh_decode_image(src.bindMemory(to:UInt8.self).baseAddress,a.count,
                                    over.bindMemory(to:UInt8.self).baseAddress,b.count,sample,&w,&h,&owner,region)
                }
            }
            guard let p = pixels else { return nil }
            let cost = Int(w)*Int(h)*4
            let release:Data.Deallocator
            if let owner { release = .custom { _,_ in mh_release_image(owner) } }
            else { release = .free }
            let data = Data(bytesNoCopy:p,count:cost,deallocator:release)
            return (data,Int(w),Int(h))
        }
    }
}
