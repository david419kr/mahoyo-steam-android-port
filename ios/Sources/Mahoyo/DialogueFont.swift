import UIKit

// One active language per game. Decode on the launch queue before handing
// the store to UIKit, then reuse the same glyphs for dialogue and history.
final class DialogueFont {
    let map:GameFont
    private var pages = [String:CGImage]()
    private var glyphs = [String:[Int:UIImage]]()
    init(_ map:GameFont) { self.map = map }

    func preload(_ media:MediaStore) {
        for name in map.sheets {
            autoreleasepool { pages[name] = media.fontPage(name) }
        }
    }
    func purge() {
        pages.removeAll()
        glyphs.removeAll()
    }
    private func image(_ glyph:GameFont.Glyph,_ media:MediaStore) -> UIImage? {
        let name = glyph.sheet
        let index = Int(glyph.crop.minY)*1024+Int(glyph.crop.minX)
        if let existing = glyphs[name]?[index] { return existing }
        if pages[name] == nil { pages[name] = media.fontPage(name) }
        guard let cell = pages[name]?.cropping(to:glyph.crop) else { return nil }
        let image = UIImage(cgImage:cell)
        glyphs[name,default:[:]][index] = image
        return image
    }
    func draw(_ layout:GameTextLayout,_ media:MediaStore,visible:Int = .max,active:Int = 0,dy:CGFloat = 0) {
        guard let context = UIGraphicsGetCurrentContext() else { return }
        context.interpolationQuality = .high
        let clip = context.boundingBoxOfClipPath
        for mark in layout.marks where mark.reveal < visible {
            let rect = mark.rect.offsetBy(dx:0,dy:dy)
            guard rect.intersects(clip) else { continue }
            let alpha:CGFloat = mark.base < active ? 0.45:1
            if let glyph = mark.glyph, let cell = image(glyph,media) {
                cell.draw(in:rect,blendMode:.normal,alpha:alpha)
            } else {
                (String(mark.code) as NSString).draw(at:rect.origin,withAttributes:[
                    .font:UIFont.systemFont(ofSize:rect.height*0.87),
                    .foregroundColor:UIColor.white.withAlphaComponent(alpha)])
            }
        }
    }
}
