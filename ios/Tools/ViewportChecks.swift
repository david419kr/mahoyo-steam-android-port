import Foundation

@main enum ViewportChecks {
    static func main() {
        func make(_ w:CGFloat, _ h:CGFloat, _ show:Bool?=nil, _ mode:Int=2, _ play:Bool=true,
                  _ dynamic:Bool=true) -> Viewport {
            let screen = CGRect(x:0,y:0,width:w,height:h)
            return Viewport(bounds:screen, menu:show ?? Viewport.defaultMenu(screen.size),
                            dynamic:dynamic,dialogue:mode,canDetach:play,panelScale:1)
        }
        let box = CGRect(x:0,y:0,width:1920,height:1080)
        let wide = make(948,406)
        precondition(wide.menu == .sides && wide.content.width == 812 && wide.panel.height == 0)
        precondition(wide.destination(box,background:true).width == wide.area.width)
        precondition(wide.destination(box,background:true).height > wide.area.height)
        precondition(wide.destination(box,background:false) == wide.frame)
        let rails = wide.presentation(title:false)
        precondition(rails.screen == wide.bounds && rails.source == wide.area)
        precondition(wide.presentation(title:true).source == wide.bounds)
        precondition(make(948,406,false).presentation(title:false).source == wide.bounds)
        let tap = CGPoint(x:1528,y:499)
        let mapped = wide.destination(CGRect(origin:tap,size:.zero),background:false)
        precondition(abs(wide.point(mapped.origin).x-tap.x)<0.0001)
        precondition(make(775,360).menu == .none)
        precondition(make(776,360).menu == .sides)
        precondition(make(800,450).menu == .none && make(800,450,true).menu == .bottom)
        precondition(make(800,560,false).panel.height>0 && make(800,559,false).panel.height==0)
        let tablet = make(1024,768)
        precondition(tablet.menu == .bottom && tablet.panel.height==204)
        func paired(_ w:CGFloat,_ h:CGFloat,_ mode:Int,_ shown:Bool,_ menu:Bool) -> Viewport {
            Viewport(bounds:CGRect(x:0,y:0,width:w,height:h),menu:menu,dynamic:true,
                     dialogue:mode,canDetach:true,panelScale:0.8,sideInset:54,showPanel:shown)
        }
        for (w,h,mode) in [(1366,1024,2),(1024,768,2),(800,560,2),(948,406,1)] {
            let open = paired(CGFloat(w),CGFloat(h),mode,true,false)
            let closed = paired(CGFloat(w),CGFloat(h),mode,false,true)
            precondition(open.pairsDialogueWithMenu && closed.pairsDialogueWithMenu)
            precondition(open.menu == .bottom && open.bar == 44 && open.panel.width == open.bounds.width)
            precondition(open.panel.maxY+44 == open.bounds.maxY && open.panel.height > 0)
            precondition(closed.panel.isEmpty && closed.menu == .none && closed.area == closed.bounds)
            precondition(paired(CGFloat(w),CGFloat(h),mode,true,true) == open)
        }
        precondition(!make(1024,768,false,0).pairsDialogueWithMenu)
        precondition(!make(1024,768,false,2,false).pairsDialogueWithMenu)
        precondition(!make(800,559,true).pairsDialogueWithMenu)
        for (w,h) in [(1024,768),(1194,834),(1366,1024),(834,1194)] {
            let pad = make(CGFloat(w),CGFloat(h),true,1)
            precondition(pad.menu == .bottom && pad.bar == 44)
            precondition(pad.panel.maxY == pad.content.maxY && pad.panel.maxY+pad.bar == pad.bounds.maxY)
            precondition(pad.area.maxY == pad.panel.minY && pad.panel.height == 204)
        }
        precondition(make(1024,768,true).panel.height == 204)
        let folded = make(842,760)
        precondition(folded.menu == .bottom && folded.panel.height == 204)
        precondition(folded.frame.maxY == folded.panel.minY)
        precondition(make(842,760,true,1,false).panel.isEmpty)
        let locked = make(948,406,true,1,true,false)
        precondition(locked.menu == .bottom && locked.panel.height == 120 && locked.destination(box,background:true)==locked.frame)
        let split = locked.presentation(title:false)
        precondition(split.screen.width == locked.bounds.width && split.screen.maxY == locked.panel.minY)
        precondition(split.source.width == locked.content.width && split.source.height == locked.area.height)
        precondition(AmbientSizes.passes(width:1920,height:1080,strength:0).isEmpty)
        let chain = AmbientSizes.passes(width:1920,height:1080,strength:50)
        precondition(chain.map(\.width) == [960,480,240,120,76,76,76])
        precondition(chain.map(\.height) == [540,270,135,68,43,43,43])
        precondition(AmbientSizes.passes(width:3840,height:2160,strength:1).last?.width == 512)
        print("Viewport: menu boundaries, panel, cover, fit, input passed")
    }
}
