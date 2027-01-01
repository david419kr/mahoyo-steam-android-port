import Foundation

enum ManualSlots {
    static let pages = 6
    static let columns = 5
    static let rows = 4
    static let perPage = columns*rows
    static let count = pages*perPage
    static let all = 1...count
    static func slots(on page:Int) -> ClosedRange<Int> {
        (page*perPage+1)...((page+1)*perPage)
    }
}

struct CloudPair:Codable {
    var remote:Int
    var localHash:String?
    var remoteHash:String?
}

struct CloudPlan {
    enum Action { case none,push,pull,conflict }
    var pairs:[CloudPair]
    var actions:[Action]
    static let count = ManualSlots.count
    static var initial:[CloudPair] { (0..<count).map { CloudPair(remote:$0) } }

    // Keep collision remaps and receipts from the original 12-slot journal.
    static func expanded(_ pairs:[CloudPair]) -> [CloudPair]? {
        guard pairs.count == 12 || pairs.count == count,
              Set(pairs.map(\.remote)) == Set(pairs.indices) else { return nil }
        return pairs + (pairs.count..<count).map { CloudPair(remote:$0) }
    }

    init?(pairs:[CloudPair],local:[String?],remote:[String?]) {
        guard pairs.count==Self.count,local.count==Self.count,remote.count==Self.count,
              Set(pairs.map(\.remote)) == Set(0..<Self.count) else { return nil }
        self.pairs = pairs
        actions = Array(repeating:.none,count:Self.count)
        for i in pairs.indices {
            let p = pairs[i], a = local[i], b = remote[p.remote]
            // Neither side propagates deletions.
            if a == nil { actions[i] = b == nil || b == p.remoteHash ? .none : .pull }
            else if b == nil { actions[i] = a == p.localHash ? .none : .push }
            else if a == p.localHash { actions[i] = b == p.remoteHash ? .none : .pull }
            else { actions[i] = b == p.remoteHash ? .push : .conflict }
        }
        for i in pairs.indices where actions[i] == .conflict {
            guard let j = pairs.indices.first(where:{
                local[$0] == nil && remote[self.pairs[$0].remote] == nil && actions[$0] == .none
            }) else { continue }
            let occupied = self.pairs[i].remote
            self.pairs[i] = CloudPair(remote:self.pairs[j].remote)
            self.pairs[j] = CloudPair(remote:occupied)
            actions[i] = .push
            actions[j] = .pull
        }
    }
}
