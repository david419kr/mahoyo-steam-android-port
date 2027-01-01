import Foundation

@main enum FontChecks {
    static func main() throws {
        let engine = URL(fileURLWithPath:CommandLine.arguments[1])
        let index = try String(contentsOf:engine.appendingPathComponent("meta/media.tsv"),encoding:.utf8)
        let files = Set(index.split(separator:"\n").compactMap { $0.split(separator:" ").first })
        for (locale,suffix) in [("ko","ko"),("ja","ja"),("en","en"),("zh-Hans","zc"),("zh-Hant","zt")] {
            let font = try GameFont(folder:engine.appendingPathComponent("fonts"),locale:locale)
            let script = try String(contentsOf:engine.appendingPathComponent("text/script_text_\(suffix).ctd"),encoding:.utf8)
            for code in Set(script.unicodeScalars) where code != "\n" && code != "\r" && code != "\u{feff}" {
                precondition(font.glyph(code) != nil, "\(locale) missing \(code)")
            }
            for sheet in font.sheets { precondition(files.contains(sheet[...]),sheet) }
            print(locale,font.sheets.count,"sheets")
            if locale == "en" {
                let w = CGFloat(font.glyph("A")!.crop.width)
                let latin = GameTextLayout("A.",font:font,size:73,width:w)
                precondition(latin.end(2).x > w && latin.end(2).y == 0)
            }
            if locale != "ko" { continue }
            let g = font.glyph("가")!
            precondition(g.sheet == "font_ko_001.mzp" && g.crop == CGRect(x:292,y:219,width:73,height:73))
            let run = GameTextLayout("@i가@r @o<나|다라>\nA",font:font,size:73,width:200)
            precondition(run.ends.count == 4 && run.marks.count == 6)
            precondition(run.marks[0].glyph?.sheet == "font_ko_italic_00.mzp")
            precondition(run.end(2).x == 67+26 && run.end(3).x == 67+26+73)
            precondition(run.marks[3].reveal == 2 && run.marks[4].reveal == 2)
            precondition(run.end(4) == CGPoint(x:58,y:run.lineHeight))
            let tail = GameTextLayout("가.@r 　\n나。",font:font,size:73,width:73)
            precondition(tail.end(2) == CGPoint(x:94,y:0))
            precondition(tail.end(4) == tail.end(2) && tail.marks[2].reveal == 4)
            precondition(tail.end(6).x > 73 && tail.end(6).y == tail.lineHeight)
            let feather = GameTextLayout("가 　",font:font,size:73,width:73)
            precondition(feather.end(3) == CGPoint(x:73,y:0) && feather.height(3) == feather.height(1))
            let middle = GameTextLayout("가.나",font:font,size:73,width:73)
            precondition(middle.end(2).y == middle.lineHeight)
            let wrap = GameTextLayout("가<나다|라>",font:font,size:20,width:50)
            precondition(wrap.end(1).y == 0 && wrap.end(2).y == wrap.lineHeight && wrap.end(3).x == 40)
        }
    }
}
