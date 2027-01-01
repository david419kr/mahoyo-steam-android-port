import Foundation

/// An affine sprite in normalized output coordinates. The four corners are in
/// texture order, so mirrors and rotations do not require a different UV path.
struct SceneTile {
    typealias Vec = SIMD4<Float>
    struct Key:Hashable {
        let image:String
        let x:Int
        let y:Int
    }
    let nearby:Bool
    let key:Key
    let top:Vec
    let bottom:Vec
    let uv:Vec
    let region:[UInt32]

    // Group native 510×254 interiors into roughly 2 MiB uploads.
    static func covering(_ image:String,width:Int,height:Int,top:Vec,bottom:Vec,clip:Vec,margin:Float = 0) -> [SceneTile] {
        var result = [SceneTile]()
        let start = SIMD2(top.x,top.y)
        let across = SIMD2(top.z,top.w)-start
        let down = SIMD2(bottom.x,bottom.y)-start
        func vertex(_ x:Int,_ y:Int) -> SIMD2<Float> {
            start + across*(Float(x)/Float(width)) + down*(Float(y)/Float(height))
        }
        for y in stride(from:0,to:height,by:508) {
            let b = min(y+508,height)
            for x in stride(from:0,to:width,by:1020) {
                let r = min(x+1020,width)
                let p = vertex(x,y), q = vertex(r,y), s = vertex(x,b), t = vertex(r,b)
                let gapX = max(clip.x-max(p.x,q.x,s.x,t.x),min(p.x,q.x,s.x,t.x)-clip.z)
                let gapY = max(clip.y-max(p.y,q.y,s.y,t.y),min(p.y,q.y,s.y,t.y)-clip.w)
                let distance = max(gapX,gapY)
                if distance >= margin { continue }
                // Include neighboring texels for bilinear sampling at the seam.
                let left = max(x-1,0), right = min(r+1,width)
                let first = max(y-1,0), last = min(b+1,height)
                let w = Float(right-left), h = Float(last-first)
                result.append(SceneTile(nearby:distance>=0,key:Key(image:image,x:x,y:y),
                    top:Vec(p.x,p.y,q.x,q.y),bottom:Vec(s.x,s.y,t.x,t.y),
                    uv:Vec(Float(x-left)/w,Float(y-first)/h,Float(r-x)/w,Float(b-y)/h),
                    region:[UInt32(left),UInt32(first),UInt32(right),UInt32(last)]))
            }
        }
        return result
    }
}
