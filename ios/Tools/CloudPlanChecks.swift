import Foundation
@main enum CloudPlanChecks {
    static func main() {
        var local = [String?](repeating:nil,count:ManualSlots.count),cloud = local
        precondition((0..<6).flatMap { ManualSlots.slots(on:$0) } == Array(1...120))
        var legacy = Array(CloudPlan.initial.prefix(12))
        legacy.swapAt(0,11)
        legacy[0].localHash = "kept"; legacy[11].remoteHash = "remote"
        let upgraded = CloudPlan.expanded(legacy)!
        precondition(upgraded.count==120 && upgraded[0].remote==11 && upgraded[0].localHash=="kept")
        precondition(upgraded[11].remote==0 && upgraded[11].remoteHash=="remote" && upgraded[119].remote==119)
        legacy[1].remote = 12
        precondition(CloudPlan.expanded(legacy)==nil)
        var pairs = CloudPlan.initial
        local[0] = "local"; cloud[0] = "pc"
        let both = CloudPlan(pairs:pairs,local:local,remote:cloud)!
        precondition(both.actions[0] == .push && both.actions[1] == .pull)
        precondition(both.pairs[0].remote==1 && both.pairs[1].remote==0)
        for i in 1..<ManualSlots.count { local[i] = "occupied" }
        precondition(CloudPlan(pairs:pairs,local:local,remote:cloud)!.actions[0] == .conflict)
        local[119] = nil
        let last = CloudPlan(pairs:pairs,local:local,remote:cloud)!
        precondition(last.pairs[0].remote==119 && last.actions[119] == .pull)
        pairs[0].localHash = "local"; pairs[0].remoteHash = "pc"
        cloud[0] = nil
        precondition(CloudPlan(pairs:pairs,local:local,remote:cloud)!.actions[0] == .none)
        cloud[0] = "pc";local[0] = nil
        precondition(CloudPlan(pairs:pairs,local:local,remote:cloud)!.actions[0] == .none)
        cloud[0] = "changed"
        precondition(CloudPlan(pairs:pairs,local:local,remote:cloud)!.actions[0] == .pull)
        pairs[1].remote=0
        precondition(CloudPlan(pairs:pairs,local:local,remote:cloud)==nil)
        print("Cloud: split, full, deletions, remote edit, duplicate mapping passed")
    }
}
