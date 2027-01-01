import Foundation

@main enum SceneTileChecks {
    static func main() {
        typealias V = SIMD4<Float>
        let screen = V(0,0,1,1)
        // A 3572×5612 forest plane covers just the visible portion of the camera.
        func forest(_ dx:Float) -> [SceneTile] {
            let x = (-2395.3+dx)/1920
            let right = x+3572.0/1920
            return SceneTile.covering("trees",width:3572,height:5612,
                top:V(x,-2580.0/1080,right,-2580.0/1080),
                bottom:V(x,3032.0/1080,right,3032.0/1080),clip:screen)
        }
        let before = forest(0), after = forest(3)
        precondition(!before.isEmpty && before.count<12)
        precondition(before.map(\.key)==after.map(\.key) && before[0].top != after[0].top)
        precondition(forest(5000).isEmpty)
        let mirror = SceneTile.covering("mirror",width:2040,height:508,
            top:V(1,0,0,0),bottom:V(1,1,0,1),clip:screen)
        precondition(mirror.count==2 && mirror[0].top.z == mirror[1].top.x)
        precondition(mirror[0].region == [0,0,1021,508] && mirror[1].region == [1019,0,2040,508])
        // Both textures sample the same uncut source coordinate at the join.
        let a = mirror[0].uv, b = mirror[1].uv
        precondition(abs((a.x+a.z)*1021 - (1019+b.x*1021)) < 0.001)
        let rotated = SceneTile.covering("rotated",width:2040,height:1016,
            top:V(1,0,1,1),bottom:V(0,0,0,1),clip:V(0,0,0.5,0.5))
        precondition(rotated.count == 1 && rotated[0].key.x==0 && rotated[0].key.y==508)
        let edge = SceneTile.covering("enter",width:1020,height:508,
            top:V(1.03,0,2,0),bottom:V(1.03,1,2,1),clip:screen,margin:0.055)
        precondition(edge.count == 1 && edge[0].nearby)
        print("Scene tiles: pan reuse, culling, mirror seams and rotation passed")
    }
}
