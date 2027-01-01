import Foundation

// CCIT indices are stored by UTF-8 byte sequence, not Unicode scalar value.
// Full-width sheets omit rectangles and use a 14 by 7 grid of 73-pixel cells.
struct GameFont {
    struct Glyph {
        let sheet:String
        let crop:CGRect
    }
    enum Invalid:Error { case table }
    let locale:String
    private(set) var regular = [Unicode.Scalar:Glyph]()
    private(set) var italic = [Unicode.Scalar:Glyph]()
    var sheets:Set<String> { Set(regular.values.map(\.sheet)).union(italic.values.map(\.sheet)) }

    init(fallback locale:String) { self.locale=locale }

    init(folder:URL,locale:String) throws {
        self.locale = locale
        let codes = ["ja","en","zh-Hans","zh-Hant","ko"]
        guard let id = codes.firstIndex(of:locale) else { throw Invalid.table }
        let prefix = "font_\( ["ja","en","zc","zt","ko"][id] )_"
        for (kind,pattern) in [("0001","%03d"),("0000","h%02d"),("0100","italic_%02d")] {
            let url = folder.appendingPathComponent("font0\(id)\(kind).ccit.bin")
            let bytes = try Data(contentsOf:url)
            func word(_ i:Int) throws -> Int {
                guard i>=0,i+4<=bytes.count else { throw Invalid.table }
                return bytes.withUnsafeBytes { Int(UInt32(littleEndian:$0.loadUnaligned(fromByteOffset:i,as:UInt32.self))) }
            }
            let count = try word(0)
            guard count>0, count<=65536, try word(4)==8 else { throw Invalid.table }
            let start = 8+count*8
            let coordinates = try word(start)
            if coordinates>0 {
                guard coordinates==count, try word(start+4)==20, bytes.count==start+8+20*count else { throw Invalid.table }
            } else if bytes.count != start+4 { throw Invalid.table }
            var pages = [Int:String]()
            for i in 0..<count {
                let packed = try word(8+8*i)
                let index = try word(12+8*i)
                var key = UInt32(packed).bigEndian
                let char = withUnsafeBytes(of:&key) { String(bytes:$0.drop(while:{$0==0}),encoding:.utf8) }
                guard index<count, let char, char.unicodeScalars.count==1, let code=char.unicodeScalars.first else { throw Invalid.table }
                let page,x,y,w,h:Int
                if coordinates==0 {
                    page=index/98; x=index%14*73; y=index%98/14*73; w=73; h=73
                } else {
                    let at=start+8+index*20
                    page=try word(at); x=try word(at+4); y=try word(at+8)
                    w=try word(at+12); h=try word(at+16)
                }
                guard page<256,w>0,h>0,x+w<=1024,y+h<=512 else { throw Invalid.table }
                if pages[page]==nil { pages[page]=prefix+String(format:pattern,page)+".mzp" }
                let glyph=Glyph(sheet:pages[page]!,crop:CGRect(x:x,y:y,width:w,height:h))
                if kind=="0100" { italic[code]=glyph } else { regular[code]=glyph }
            }
        }
    }

    func glyph(_ code:Unicode.Scalar,italic slanted:Bool=false) -> Glyph? {
        if slanted,let found=italic[code] { return found }
        return regular[code]
    }
}

// A layout is reused for every reveal step on the same page. Keep ruby and
// its base together; annotation characters do not advance the VM text clock.
struct GameTextLayout {
    struct Mark {
        let glyph:GameFont.Glyph?
        let code:Unicode.Scalar
        let rect:CGRect
        let reveal:Int
        let base:Int
    }
    private(set) var marks = [Mark]()
    private(set) var ends = [CGPoint]()
    let lineHeight:CGFloat
    let size:CGFloat
    private static let hanging = Set(".,。、，．!?！？:;：；」』\"'”’)]}）］｝〉》】〕〗〙〛…‥".unicodeScalars)
    private static let controls = try! NSRegularExpression(pattern:"<([^>|]+)\\|([^>]*)>|@(?:[oirz]|a[12]|c[0-9])|</?[iI][^>]*>|<[fF][rR][^>]*>")
    init(_ text:String, font:GameFont, size:CGFloat, width:CGFloat, initialItalic:Bool=false) {
        self.size=size
        lineHeight = size*1.65
        var x:CGFloat=0,y:CGFloat=0
        var italic=initialItalic
        var line = [(body:[Unicode.Scalar],ruby:[Unicode.Scalar],italic:Bool)]()
        func step(_ code:Unicode.Scalar,_ point:CGFloat,_ slant:Bool) -> CGFloat {
            (font.glyph(code,italic:slant)?.crop.width ?? 73)*point/73
        }
        func newline() { x=0; y+=lineHeight }
        func place(_ chars:[Unicode.Scalar],_ reading:[Unicode.Scalar],_ italic:Bool,hang:Bool = false) {
            guard !chars.isEmpty else { return }
            let small = size*0.47
            let bodyWidth = chars.reduce(CGFloat(0)) { $0+step($1,size,italic) }
            let rubyWidth = reading.reduce(CGFloat(0)) { $0+step($1,small,false) }
            let span = max(bodyWidth,rubyWidth)
            if !hang && x>0 && x+span>width && span<=width { newline() }
            let first = ends.count
            var rx=x+max(0,(span-rubyWidth)/2)
            x += max(0,(span-bodyWidth)/2)
            for c in chars {
                let dx=step(c,size,italic)
                if !hang && x>0 && x+dx>width+0.01 { newline() }
                let rect=CGRect(x:x,y:y+size*0.48,width:dx,height:size)
                marks.append(Mark(glyph:font.glyph(c,italic:italic),code:c,rect:rect,reveal:ends.count,base:ends.count))
                x+=dx
                ends.append(CGPoint(x:x,y:y))
            }
            x+=max(0,(span-bodyWidth)/2)
            for (i,c) in reading.enumerated() {
                let dx=step(c,small,false)
                let at=first+i*chars.count/reading.count
                marks.append(Mark(glyph:font.glyph(c),code:c,rect:CGRect(x:rx,y:y,width:dx,height:small),reveal:at,base:first))
                rx+=dx
            }
        }
        func finishLine() {
            // Source padding advances the VM clock without moving the feather.
            var padding = 0
            while let last = line.last, last.ruby.isEmpty, last.body.allSatisfy({ $0.properties.isWhitespace }) {
                padding += line.removeLast().body.count
            }
            for (index,run) in line.enumerated() {
                if index == line.count-1, run.ruby.isEmpty, let last = run.body.last, Self.hanging.contains(last) {
                    // An English word may include its final punctuation.
                    place(Array(run.body.dropLast()),[],run.italic)
                    place([last],[],run.italic,hang:x>0 && x<=width+0.01)
                } else {
                    place(run.body,run.ruby,run.italic)
                }
            }
            ends.append(contentsOf:repeatElement(ends.last ?? .zero,count:padding))
            line.removeAll(keepingCapacity:true)
        }
        func normal(_ raw:String) {
            var word=[Unicode.Scalar]()
            for c in raw.unicodeScalars {
                if font.locale=="en", c.isASCII, c.value>32 {
                    word.append(c)
                } else {
                    if !word.isEmpty { line.append((word,[],italic)); word=[] }
                    if c=="\n" { finishLine(); newline() } else { line.append(([c],[],italic)) }
                }
            }
            if !word.isEmpty { line.append((word,[],italic)) }
        }
        let source=text as NSString
        var pos=0
        for m in Self.controls.matches(in:text,range:NSRange(location:0,length:source.length)) {
            normal(source.substring(with:NSRange(location:pos,length:m.range.location-pos)))
            if m.range(at:1).location != NSNotFound {
                let base=source.substring(with:m.range(at:1)).replacingOccurrences(of:"@o",with:"")
                let ruby=source.substring(with:m.range(at:2)).replacingOccurrences(of:"@o",with:"")
                line.append((Array(base.unicodeScalars),Array(ruby.unicodeScalars),italic))
            } else {
                let tag=source.substring(with:m.range).lowercased()
                if tag=="@i" || tag.hasPrefix("<i") { italic=true }
                else if tag=="@r" || tag.hasPrefix("</i") || tag.hasPrefix("<fr") { italic=false }
            }
            pos=NSMaxRange(m.range)
        }
        normal(source.substring(from:pos))
        finishLine()
    }
    func end(_ visible:Int) -> CGPoint {
        let n=min(ends.count,visible)
        return n>0 ? ends[n-1] : .zero
    }
    func height(_ visible:Int) -> CGFloat { ceil(end(visible).y+lineHeight) }
}
