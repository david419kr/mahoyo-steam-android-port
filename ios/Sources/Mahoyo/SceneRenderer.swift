import UIKit
import Metal
import QuartzCore

private typealias Vec = SIMD4<Float>
private let unit = Vec(0,0,1,1)
private func vec(_ x:CGFloat,_ y:CGFloat,_ z:CGFloat,_ w:CGFloat) -> Vec {
    Vec(Float(x),Float(y),Float(z),Float(w))
}

final class MetalSurface: UIView {
    override class var layerClass:AnyClass { CAMetalLayer.self }
    var metal:CAMetalLayer { layer as! CAMetalLayer }
}

private final class Texture {
    let value:MTLTexture
    init(_ texture:MTLTexture) { value = texture }
}

final class SceneRenderer {
    let device:MTLDevice
    let media:MediaStore
    let ornaments:(UIImage,UIImage)?
    private let commands:MTLCommandQueue
    private let normal, subtract, multiply, finish, blurPass:MTLRenderPipelineState
    private var windowSurface:MTLTexture?
    private var windowContents:NSArray?
    private var reductions = [MTLTexture]()
    private var liveBlur:MTLTexture?
    private var frozenBlur:MTLTexture?
    private var lastBlur:CGFloat = -1
    private let cache = NSCache<NSString,Texture>()
    // Only the working set of the current paint is pinned. The outgoing
    // transition is captured once and never displaces live scrolling tiles.
    private var tiles = [SceneTile.Key:MTLTexture]()
    private var nextTile:SceneTile?
    private let white, palette:MTLTexture
    private var current,old,under:MTLTexture?
    private var frozenID = ""
    private var frozenBounds = unit
    private var lastSize = CGSize.zero
    private var lastView:Viewport?
    private var previousLayers:NSArray?
    private var previousParticles:NSDictionary?
    private var hasCover = false
    private var locale = ""
    private var resolved = [String:String]()
    private let worker = DispatchQueue(label:"Mahoyo.graphics",qos:.userInteractive)
    private let prefetch = OperationQueue()
    private var lastHints:NSArray?
    private var pendingImages = [String]()
    private var working = false
    var isBusy:Bool { working }
    private var pending:(()->Void)?

    init(media:MediaStore) throws {
        self.media = media
        ornaments = media.ornaments()
        guard let gpu = MTLCreateSystemDefaultDevice(), let queue = gpu.makeCommandQueue(),
              let source = Bundle.main.url(forResource:"Scene",withExtension:"metal") else { throw Failure("Metal unavailable") }
        device = gpu
        commands = queue
        let lib = try gpu.makeLibrary(source:String(contentsOf:source,encoding:.utf8),options:nil)
        func pipeline(_ fragment:String, _ blend:Bool, subtract:Bool = false, multiply:Bool = false) throws -> MTLRenderPipelineState {
            let d = MTLRenderPipelineDescriptor()
            d.vertexFunction = lib.makeFunction(name:"sceneQuad")
            d.fragmentFunction = lib.makeFunction(name:fragment)
            let color = d.colorAttachments[0]!
            color.pixelFormat = .bgra8Unorm
            color.isBlendingEnabled = blend
            color.sourceRGBBlendFactor = .one
            color.sourceAlphaBlendFactor = .one
            color.destinationRGBBlendFactor = .oneMinusSourceAlpha
            color.destinationAlphaBlendFactor = .oneMinusSourceAlpha
            if multiply {
                color.sourceRGBBlendFactor = .destinationColor
            }
            if subtract {
                color.rgbBlendOperation = .reverseSubtract
                color.destinationRGBBlendFactor = .one
                color.sourceAlphaBlendFactor = .zero
                color.destinationAlphaBlendFactor = .one
            }
            return try gpu.makeRenderPipelineState(descriptor:d)
        }
        normal = try pipeline("sprite",true)
        multiply = try pipeline("sprite",true,multiply:true)
        subtract = try pipeline("sprite",true,subtract:true)
        finish = try pipeline("compose",false)
        blurPass = try pipeline("ambient",false)
        white = try Self.upload(gpu,Data([255,255,255,255]),1,1)
        var lut = [UInt8](repeating:255,count:256*83*4)
        for i in 3...82 where i==3 || i>=8 {
            let file = engineRoot.appendingPathComponent("meta/color\(i)-rgb.bin")
            if let data = try? Data(contentsOf:file), data.count == 768 {
                for j in 0..<256 {
                    let offset = (i*256+j)*4
                    for k in 0..<3 { lut[offset+k] = data[j*3+k] }
                }
            }
        }
        palette = try Self.upload(gpu,Data(lut),256,83)
        cache.totalCostLimit = 176*1024*1024
        prefetch.qualityOfService = .utility
        prefetch.maxConcurrentOperationCount = 1
    }
    private static func upload(_ gpu:MTLDevice,_ pixels:Data,_ w:Int,_ h:Int) throws -> MTLTexture {
        let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat:.rgba8Unorm,width:w,height:h,mipmapped:false)
        d.storageMode = .shared
        d.usage = .shaderRead
        guard let texture = gpu.makeTexture(descriptor:d) else { throw Failure("Texture \(w)×\(h)") }
        pixels.withUnsafeBytes { texture.replace(region:MTLRegionMake2D(0,0,w,h),mipmapLevel:0,withBytes:$0.baseAddress!,bytesPerRow:w*4) }
        return texture
    }
    func purge() {
        prefetch.cancelAllOperations()
        cache.removeAllObjects()
        worker.async { [weak self] in
            self?.tiles.removeAll()
            self?.windowContents = nil
            self?.windowSurface = nil
        }
    }

    // Treat VM hints as speculative. Bound the queue so a rapid skip cannot
    // leave a tail of stale reads behind the foreground scene.
    func warm(_ scene:Row) {
        let hints = scene["preloads"] as? NSArray
        // A fade can start without VM hints. Decode already staged, invisible
        // root images during the preceding scene instead of on the first fade tick.
        var staged = [String]()
        for layer in scene.rows("layers") where layer.num("alpha",1)<=0 && layer.num("parent",-1)<0 {
            let name = layer.str("image")
            if !name.isEmpty && !staged.contains(name) { staged.append(name) }
            if staged.count == 2 { break }
        }
        if hints == lastHints && pendingImages == staged { return }
        pendingImages = staged
        lastHints = hints
        prefetch.cancelAllOperations()
        var names = staged
        for row in scene.rows("preloads").reversed() {
            let base = row.str("base",row.str("name"))
            guard !base.isEmpty, let dot = base.lastIndex(of:".") else { continue }
            let range = row.str("kind") == "range"
            let x = Int(row.num(range ? "xMin":"variantX"))
            let y = Int(row.num(range ? "yMin":"variantY"))
            let right = range ? min(x+7,Int(row.num("xMax"))) : x
            let bottom = range ? min(y+7,Int(row.num("yMax"))) : y
            guard x<=right, y<=bottom else { continue }
            for i in x...right {
                for j in y...bottom {
                    let name = i==0 && j==0 ? base : String(base[..<dot])+String(format:"_%02d_%02d",i,j)+String(base[dot...])
                    if !names.contains(name) { names.append(name) }
                    if names.count == 4 { break }
                }
                if names.count == 4 { break }
            }
            if names.count == 4 { break }
        }
        for name in names {
            prefetch.addOperation { [weak self] in
                guard let self else { return }
                autoreleasepool { _ = self.decodedTexture(self.media.key(name)) }
            }
        }
    }
    private func assetKey(_ name:String) -> String {
        if let key = resolved[name] { return key }
        let key = media.key(name)
        resolved[name] = key
        return key
    }
    func texture(_ name:String) -> MTLTexture? {
        if name.isEmpty { return white }
        return decodedTexture(assetKey(name))
    }
    private func decodedTexture(_ key:String) -> MTLTexture? {
        if let found = cache.object(forKey:key as NSString) { return found.value }
        guard let (data,w,h) = media.pixels(key),let image = try? Self.upload(device,data,w,h) else { return nil }
        cache.setObject(Texture(image),forKey:key as NSString,cost:w*h*4)
        return image
    }
    // UIKit cannot snapshot CAMetalLayer via drawHierarchy. Only read back
    // the paused scene on an explicit save, never during presentation.
    func snapshot(_ ready:@escaping (UIImage)->Void) {
        worker.async { [weak self] in
            guard let self, let current = self.current, let buffer = self.commands.makeCommandBuffer() else { return }
            let w = current.width, h = current.height
            let pitch = (w*4+255) & ~255
            guard let staging = self.device.makeBuffer(length:pitch*h,options:.storageModeShared),
                  let blit = buffer.makeBlitCommandEncoder() else { return }
            blit.copy(from:current,sourceSlice:0,sourceLevel:0,sourceOrigin:MTLOrigin(x:0,y:0,z:0),
                      sourceSize:MTLSize(width:w,height:h,depth:1),to:staging,destinationOffset:0,
                      destinationBytesPerRow:pitch,destinationBytesPerImage:pitch*h)
            blit.endEncoding()
            buffer.addCompletedHandler { command in
                guard command.status == .completed else { return }
                let data = Data(bytes:staging.contents(),count:pitch*h)
                let format = CGBitmapInfo.byteOrder32Little.union(CGBitmapInfo(rawValue:CGImageAlphaInfo.premultipliedFirst.rawValue))
                guard let provider = CGDataProvider(data:data as CFData),
                      let cg = CGImage(width:w,height:h,bitsPerComponent:8,bitsPerPixel:32,bytesPerRow:pitch,
                        space:CGColorSpaceCreateDeviceRGB(),bitmapInfo:format,provider:provider,decode:nil,
                        shouldInterpolate:true,intent:.defaultIntent) else { return }
                DispatchQueue.main.async { ready(UIImage(cgImage:cg)) }
            }
            buffer.commit()
        }
    }
    private func target(_ w:Int,_ h:Int) -> MTLTexture? {
        let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat:.bgra8Unorm,width:w,height:h,mipmapped:false)
        d.storageMode = .private
        d.usage = [.renderTarget,.shaderRead]
        return device.makeTexture(descriptor:d)
    }

    // Keep only the latest waiting frame. One render queue owns the texture and
    // transition caches; input and VM callbacks never wait on archive reads.
    func present(_ scene:Row,_ vp:Viewport,_ display:Display,_ surface:CAMetalLayer,done:@escaping (Bool)->Void) {
        let run = { [weak self] in
            guard let self else { return }
            self.working = true
            let complete: (Bool)->Void = { [weak self] ok in
                DispatchQueue.main.async {
                    guard let self else { return }
                    self.working = false
                    let next = self.pending
                    self.pending = nil
                    done(ok)
                    next?()
                }
            }
            self.worker.async {
                autoreleasepool {
                    guard let buffer = self.render(scene,vp,display,surface) else {
                        self.previousLayers = nil
                        self.windowContents = nil
                        self.frozenID = ""
                        complete(false)
                        return
                    }
                    buffer.addCompletedHandler { command in
                        complete(command.status == .completed)
                    }
                    buffer.commit()
                    // Decode at most one neighboring tile while the GPU works.
                    // Re-evaluate the edge on the next frame instead of queuing a pan.
                    if let piece = self.nextTile, self.tiles[piece.key] == nil {
                        var source:MediaStore.ImageSource?
                        self.tiles[piece.key] = self.uploadTile(piece,source:&source)
                    }
                }
            }
        }
        if working { pending = run } else { run() }
    }

    private func encoder(_ buffer:MTLCommandBuffer, _ target:MTLTexture,_ clear:Bool,transparent:Bool=false) -> MTLRenderCommandEncoder {
        let pass = MTLRenderPassDescriptor()
        let color = pass.colorAttachments[0]!
        color.texture = target
        color.loadAction = clear ? .clear : .load
        color.storeAction = .store
        color.clearColor = MTLClearColorMake(0,0,0,transparent ? 0:1)
        let encoder = buffer.makeRenderCommandEncoder(descriptor:pass)!
        encoder.setRenderPipelineState(normal)
        encoder.setFragmentTexture(palette,index:1)
        return encoder
    }
    private func issue(_ encoder:MTLRenderCommandEncoder, _ p:[Vec]) {
        p.withUnsafeBytes { bytes in
            encoder.setVertexBytes(bytes.baseAddress!,length:48,index:0)
            encoder.setFragmentBytes(bytes.baseAddress!,length:bytes.count,index:0)
        }
        encoder.drawPrimitives(type:.triangleStrip,vertexStart:0,vertexCount:4)
    }

    // Intermediate targets are reused across both images of a transition.
    // Only their two final, low-resolution outputs must stay independent.
    private func ambient(_ image:MTLTexture, _ bounds:Vec, _ uv:Vec, _ size:CGSize,
                         _ strength:CGFloat, _ buffer:MTLCommandBuffer, _ cached:MTLTexture?) -> MTLTexture? {
        if strength <= 0 || (bounds == unit && uv == unit) { return nil }
        let levels = AmbientSizes.passes(width:Int(size.width),height:Int(size.height),strength:strength)
        var source = image
        var box = uv
        let w = Float(source.width), h = Float(source.height)
        var edge = Vec((floor(bounds.x*w+0.501)+0.5)/w,(floor(bounds.y*h+0.501)+0.5)/h,
                       (ceil(bounds.z*w-0.501)-0.5)/w,(ceil(bounds.w*h-0.501)-0.5)/h)
        for (i,level) in levels.enumerated() {
            let final = i == levels.count-1
            let reuse = final ? cached : (i<reductions.count ? reductions[i] : nil)
            let dest:MTLTexture
            if let reuse, reuse.width==level.width && reuse.height==level.height { dest = reuse }
            else {
                guard let next = target(level.width,level.height) else { return nil }
                dest = next
                if !final {
                    if i==reductions.count { reductions.append(dest) } else { reductions[i] = dest }
                }
            }
            let draw = encoder(buffer,dest,true)
            draw.setRenderPipelineState(blurPass)
            draw.setFragmentTexture(source,index:0)
            let x = 1/Float(level.width), y = 1/Float(level.height)
            let tap = final ? Vec(0,y,0,0) : i == levels.count-2 ? Vec(x,0,0,0) : Vec(box.z*x/4,box.w*y/4,1,0)
            issue(draw,[Vec(0,0,1,0),Vec(0,1,1,1),box,edge,tap])
            draw.endEncoding()
            source = dest
            box = unit
            edge = Vec(x/2,y/2,1-x/2,1-y/2)
        }
        return source
    }

    private func render(_ scene:Row,_ vp:Viewport,_ display:Display,_ surface:CAMetalLayer) -> MTLCommandBuffer? {
        let (output,source) = vp.presentation(title:scene.str("scene")=="title")
        let uv = vec((output.minX-source.minX)/source.width,(output.minY-source.minY)/source.height,
                     output.width/source.width,output.height/source.height)
        let pixels = surface.drawableSize
        let size = CGSize(width:(pixels.width*source.width/output.width).rounded(),
                          height:(pixels.height*source.height/output.height).rounded())
        let w = Int(size.width),h = Int(size.height)
        guard w>0,h>0,let buffer = commands.makeCommandBuffer() else { return nil }
        let blur = display.ambient && display.dim<100 ? display.blur : 0
        if size != lastSize || lastView != vp || locale != display.locale || lastBlur != blur {
            reductions.removeAll()
            liveBlur = nil
            frozenBlur = nil
            lastBlur = blur
            if lastSize != size { current = target(w,h); old = nil; under = nil }
            previousLayers = nil
            frozenID = ""
            lastView = vp
            windowContents = nil
            windowSurface = nil
            lastSize = size
            tiles.removeAll()
            resolved.removeAll()
            locale = display.locale
        }
        guard let current else { return nil }
        let layers = scene["layers"] as? NSArray
        let particles = scene["particles"] as? NSDictionary
        nextTile = nil
        var used = [SceneTile.Key:MTLTexture]()
        let repaint = layers != previousLayers || particles != previousParticles
        if repaint {
            hasCover = paint(scene,vp,buffer,current,used:&used)
            liveBlur = ambient(current,hasCover ? unit:frameBounds(vp),uv,pixels,blur,buffer,liveBlur)
            previousLayers = layers
            previousParticles = particles
        }
        let t = scene.row("transition")
        let id = t.str("id")
        if id != frozenID {
            if !id.isEmpty {
                if old == nil { old = target(w,h) }
                guard let old else { return nil }
                let covered = paint(t.row("old"),vp,buffer,old,used:&used)
                frozenBounds = covered ? unit : frameBounds(vp)
                frozenBlur = ambient(old,frozenBounds,uv,pixels,blur,buffer,frozenBlur)
            }
            frozenID = id
        }
        if repaint { tiles = used }
        let mask = t.num("maskId")>0 ? texture(t.str("mask")) : nil
        guard let drawable = surface.nextDrawable() else { return nil }
        let draw = encoder(buffer,drawable.texture,true)
        draw.setRenderPipelineState(finish)
        draw.setFragmentTexture(current,index:0)
        draw.setFragmentTexture(old ?? current,index:1)
        draw.setFragmentTexture(mask ?? white,index:2)
        draw.setFragmentTexture(liveBlur ?? white,index:3)
        draw.setFragmentTexture(frozenBlur ?? white,index:4)
        let opacity = t.num("oldOpacity")
        let strength = display.ambient ? 1-display.dim/100 : 0
        issue(draw,[Vec(0,0,1,0),Vec(0,1,1,1),uv,hasCover ? unit:frameBounds(vp),frozenBounds,
                    vec(liveBlur == nil ? 0:1,strength,opacity,mask == nil ? 0 : 1),
                    vec(t.num("progress256"),t.num("strength"),frozenBlur == nil ? 0:1,0)])
        draw.endEncoding()
        buffer.present(drawable)
        return buffer
    }

    private func uploadTile(_ piece:SceneTile,source:inout MediaStore.ImageSource?) -> MTLTexture? {
        if source == nil { source = media.source(piece.key.image) }
        guard let (data,w,h) = source?.pixels(region:piece.region) else { return nil }
        return try? Self.upload(device,data,w,h)
    }

    private func frameBounds(_ v:Viewport) -> Vec {
        let a = v.area
        return vec((v.frame.minX-a.minX)/a.width,(v.frame.minY-a.minY)/a.height,
                   (v.frame.maxX-a.minX)/a.width,(v.frame.maxY-a.minY)/a.height)
    }
    private func paint(_ scene:Row,_ vp:Viewport,_ buffer:MTLCommandBuffer,_ target:MTLTexture,used:inout [SceneTile.Key:MTLTexture]) -> Bool {
        let title = vp.dynamic && scene.str("scene") == "title"
        let area = title ? vp.bounds : vp.area
        var e = encoder(buffer,target,true)
        let w = target.width,h = target.height
        let frame = frameBounds(vp)
        let l = min(w-1,max(0,Int(frame.x*Float(w)))),t = min(h-1,max(0,Int(frame.y*Float(h))))
        let r = min(w,max(l+1,Int(ceil(frame.z*Float(w))))),b = min(h,max(t+1,Int(ceil(frame.w*Float(h)))))
        if !vp.dynamic { e.setScissorRect(MTLScissorRect(x:l,y:t,width:r-l,height:b-t)) }
        var covers = false
        var layers = scene.rows("layers")
        let count = layers.count
        for family in ["fallNote","focusLine"] {
            for item in scene.row("particles").row(family).rows("sprites") {
                var layer = item
                layer["image"] = item.str("resource")
                layer["kind"] = "event"
                layer["alpha"] = item.num("opacity8")/255
                layer["source"] = item["sourceRect"]
                layer["z"] = item["priority"]
                layers.append(layer)
            }
        }
        if layers.count != count { layers.sort { $0.num("z") < $1.num("z") } }
        // Avoid re-decoding a whole background stack on every tick when it
        // exceeds the texture cache. Small scenes keep their single draw per layer.
        var cost = 0
        var counted = Set<String>()
        for layer in layers where layer.num("alpha",1)>0 {
            let name = layer.str("image")
            guard !name.isEmpty, counted.insert(name).inserted else { continue }
            if let size = media.largeImages[assetKey(name)] {
                cost += Int(size.width*size.height)*4
                if cost > cache.totalCostLimit { break }
            }
        }
        let tiled = cost > cache.totalCostLimit
        let clip = vp.dynamic ? unit : Vec(max(0,frame.x),max(0,frame.y),min(1,frame.z),min(1,frame.w))
        func draw(_ layer:Row,into output:MTLTexture,group:MTLTexture? = nil) {
            let a = layer.num("alpha",1)
            guard a>0 else { return }
            let blend = Int(layer.num("blend"))
            let noise = layer.row("noise")
            let grain = blend==10 && !noise.isEmpty && noise.num("profile")==0
            let name = grain ? (noise.num("selector")==1 ? "noise0.mzp":"noise1.mzp") : layer.str("image")
            let kind = layer.str("kind")
            let bg = kind=="event" || kind=="cg" || kind=="bg" || kind=="background"
            if bg && vp.dynamic && layer["quad"] == nil { covers = true }
            let mapping = title && bg ? vp.titleCover : bg && vp.dynamic ? vp.cover : vp.frame
            let unitX = mapping.width / 1920 / area.width, unitY = mapping.height / 1080 / area.height
            let x = (mapping.minX-area.minX)/area.width, y = (mapping.minY-area.minY)/area.height
            let local = vec(x,y,unitX,unitY)
            let crop = layer.numbers("source")
            let tileSize = tiled && bg && group == nil && !grain && crop.isEmpty &&
                layer["quad"] == nil && layer["wave"] == nil ? media.largeImages[assetKey(name)] : nil
            let image = tileSize == nil ? group ?? texture(name) : nil
            guard let size = tileSize ?? image.map({ CGSize(width:$0.width,height:$0.height) }) else { return }
            let iw = size.width, ih = size.height
            var uv = unit
            if crop.count==4 { uv = vec(crop[0]/iw,crop[1]/ih,crop[2]/iw,crop[3]/ih) }
            var top:Vec,bottom:Vec
            let corners = layer.numbers("quad")
            if group != nil {
                top = Vec(0,0,1,0)
                bottom = Vec(0,1,1,1)
                uv = unit
            } else if grain {
                // Noise is sampled in canvas space; mode 10 uses only its RGB.
                let phase = Int(noise.num("clockMs")/max(1,noise.num("periodMs"))) & 3
                let flipX = (phase & 2) != 0, flipY = (phase & 1) != 0
                uv = Vec(flipX ? 1:0,flipY ? 1:0,flipX ? -1:1,flipY ? -1:1)
                top = vec(x,y,x+unitX*1920,y)
                bottom = vec(x,y+unitY*1080,x+unitX*1920,y+unitY*1080)
            } else if corners.count==8 {
                top = vec(x+corners[0]*unitX,y+corners[1]*unitY,x+corners[2]*unitX,y+corners[3]*unitY)
                bottom = vec(x+corners[4]*unitX,y+corners[5]*unitY,x+corners[6]*unitX,y+corners[7]*unitY)
            } else {
                var rect = layer.rect
                if rect.size.width == 0 { rect.size.width = iw }
                if rect.size.height == 0 { rect.size.height = ih }
                rect.origin.x += layer.num("pixelOffsetX")
                rect.origin.y += layer.num("pixelOffsetY")
                let angle = layer.num("rotation") * .pi/180
                let sine = sin(angle), cosine = cos(angle)
                let px = rect.origin.x + rect.size.width * layer.num("pivotX",0.5)
                let py = rect.origin.y + rect.size.height * layer.num("pivotY",0.5)
                func vertex(_ u:CGFloat,_ v:CGFloat) -> CGPoint {
                    let dx = rect.origin.x+u*rect.size.width-px,dy = rect.origin.y+v*rect.size.height-py
                    return CGPoint(x:x+(px+dx*cosine-dy*sine)*unitX,y:y+(py+dx*sine+dy*cosine)*unitY)
                }
                let p0=vertex(0,0),p1=vertex(1,0),p2=vertex(0,1),p3=vertex(1,1)
                top = vec(p0.x,p0.y,p1.x,p1.y)
                bottom = vec(p2.x,p2.y,p3.x,p3.y)
            }
            let pieces = tileSize == nil ? [] : SceneTile.covering(assetKey(name),width:Int(iw),height:Int(ih),
                                                                   top:top,bottom:bottom,clip:clip,margin:0.055)
            for piece in pieces where piece.nearby {
                if let cached = tiles[piece.key] { used[piece.key] = cached }
                else if nextTile == nil && output === current { nextTile = piece }
            }
            guard image != nil || pieces.contains(where:{ !$0.nearby }) else { return }
            let advanced = blend != 0 && blend != 3 && blend != 10 && blend != 21
            if advanced {
                if under == nil { under = self.target(w,h) }
                if let destination = under {
                    e.endEncoding()
                    let blit = buffer.makeBlitCommandEncoder()!
                    blit.copy(from:output,to:destination)
                    blit.endEncoding()
                    e = encoder(buffer,output,false)
                    if !vp.dynamic { e.setScissorRect(MTLScissorRect(x:l,y:t,width:r-l,height:b-t)) }
                }
            }
            let rule = layer.row("alphaRule"), wave = layer.row("wave")
            let mask = rule.isEmpty ? nil : texture(rule.str("image"))
            let win = layer.row("window")
            let rgb = name.isEmpty ? UInt32(layer.str("color").trimmingCharacters(in:CharacterSet(charactersIn:"#")),radix:16) ?? 0 :
                UInt32(truncatingIfNeeded:Int64(layer.num("rgb")))
            let mode = name.isEmpty ? 1 : layer.num("colorMode")
            if blend==10 { e.setRenderPipelineState(subtract) }
            if blend==21 { e.setRenderPipelineState(multiply) }
            e.setFragmentTexture(mask ?? white,index:2)
            e.setFragmentTexture(advanced ? (under ?? white):white,index:3)
            var params = [top,bottom,uv,vec(a,mode,layer.num("brightness"),layer.num("colorValue")),
                    Vec(Float((rgb>>16)&255)/255,Float((rgb>>8)&255)/255,Float(rgb&255)/255,Float(blend)),
                    local,vec(win.num("x"),win.num("y"),win.num("width"),win.num("height")),
                    vec(win.num("softEdge"),win.num("colorMode"),mask==nil ? -1:rule.num("P"),rule.num("S")),
                    vec(group == nil ? 0:1,image == nil ? 1:0,min(20,wave.num("strength")/8)/1920,wave.num("elapsedMs")/240)]
            if let image {
                e.setFragmentTexture(image,index:0)
                issue(e,params)
            } else {
                var source:MediaStore.ImageSource?
                for piece in pieces where !piece.nearby {
                    let key = piece.key
                    guard let tile = used[key] ?? tiles[key] ?? uploadTile(piece,source:&source) else { continue }
                    used[key] = tile
                    params[0] = piece.top
                    params[1] = piece.bottom
                    params[2] = piece.uv
                    e.setFragmentTexture(tile,index:0)
                    issue(e,params)
                }
            }
            if blend==10 || blend==21 { e.setRenderPipelineState(normal) }
        }

        // Window children already have absolute scene coordinates. They only
        // participate in the parent's pass, never in the root z-order.
        var children = [Int:[Row]]()
        for layer in layers {
            let parent = Int(layer.num("parent",-1))
            if parent>=0 { children[parent,default:[]].append(layer) }
        }
        for layer in layers where layer.num("parent",-1)<0 && layer.num("alpha",1)>0 {
            guard let members = children[Int(layer.num("id",-1))] else {
                draw(layer,into:target)
                continue
            }
            // Compose at full strength, then fade/clip the finished group once.
            // During a fade the parent opacity changes but the pixels may not.
            var base = layer
            base["alpha"] = 1
            base["blend"] = 0
            base["window"] = nil
            base["alphaRule"] = nil
            var parts = [base]
            for var child in members {
                if child["groupOpacityByte"] != nil { child["alpha"] = child.num("groupOpacityByte")/255 }
                parts.append(child)
            }
            let signature = parts as NSArray
            if windowSurface == nil { windowSurface = self.target(w,h) }
            guard let surface = windowSurface else { continue }
            if windowContents != signature {
                e.endEncoding()
                e = encoder(buffer,surface,true,transparent:true)
                for part in parts { draw(part,into:surface) }
                e.endEncoding()
                e = encoder(buffer,target,false)
                if !vp.dynamic { e.setScissorRect(MTLScissorRect(x:l,y:t,width:r-l,height:b-t)) }
                windowContents = signature
            }
            draw(layer,into:target,group:surface)
        }
        e.endEncoding()
        return covers
    }
}
