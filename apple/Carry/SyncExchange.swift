import Foundation

struct SyncRequest:Encodable {
    static let allowance=2_000_000
    let version=1
    let device,cursor:String
    let tag:String?
    let recent:[String]?
    let limit:Int
    let renew:Bool?
    init?(_ account:Account?,limit:Int=Self.allowance,now:Date=Date()){
        guard let account,account.cursor.contains("."),UUID(uuidString:account.device) != nil else {return nil}
        device=account.device;cursor=account.cursor
        tag=account.syncTag
        var visited=Set<String>()
        recent=account.library?.activity.compactMap{row in
            guard visited.count<48,UUID(uuidString:row.id) != nil,visited.insert(row.space).inserted else {return nil}
            return row.id
        }
        self.limit=min(100_000_000,max(Self.allowance,limit))
        renew=(account.offlineUntil ?? 0)<now.addingTimeInterval(3600).alertMS ? true:nil
    }
    func header()throws->String {
        let data=try JSONEncoder().encode(self)
        guard data.count<4096,let value=String(data:data,encoding:.ascii) else {throw CarryIssue.unconfirmed}
        return value
    }
}

struct SyncOffer:Codable {
    let owner,device,from,cursor:String
    let bytes:Int
    let full:Bool
    func matches(_ current:Account?)->Bool {
        current?.owner==owner && current?.device==device && current?.cursor==from && bytes>0
    }
}

struct SyncPatch:Decodable {
    struct Catalog:Decodable {
        let spaces:[Space]
        let worker:Worker
        let reviews:[Review]
        let library:ProjectLibrary
    }
    let version:Int
    let owner,device,from,cursor,tag:String
    let notes:[Note]
    let removed,hiddenSpaces:[String]
    let devices:[Device]
    let offlineUntil:Int64
    let replace:Catalog?
    let activity:[ActivityEvent]?
    let reset:[String]?

    func merge(_ old:Account)throws->Account {
        guard version==1,owner==old.owner,device==old.device,old.cursor==from,
              let split=cursor.lastIndex(of:"."),let prior=from.lastIndex(of:"."),
              cursor[..<split]==from[..<prior],let next=Int(cursor[cursor.index(after:split)...]),
              let last=Int(from[from.index(after:prior)...]),next>=last,!tag.isEmpty,
              devices.contains(where:{$0.id==device}) else {throw CarryIssue.unconfirmed}
        let spaces=replace?.spaces ?? old.spaces
        let scope=Set(spaces.map(\.id))
        let deleted=Set(removed)
        let updated=Set(notes.map(\.id))
        guard scope.count==spaces.count,scope.isDisjoint(with:hiddenSpaces),updated.count==notes.count,
              deleted.isDisjoint(with:updated),notes.allSatisfy({scope.contains($0.space)}) else {throw CarryIssue.unconfirmed}
        let originals=old.notes.filter{!deleted.contains($0.id) && !updated.contains($0.id) && scope.contains($0.space)}
        let library:ProjectLibrary
        if let replace {
            guard activity==nil,reset==nil,replace.library.activity.allSatisfy({scope.contains($0.space)}) else {throw CarryIssue.unconfirmed}
            library=replace.library
        } else {
            guard tag==old.syncTag,var existing=old.library,let activity,let reset,Set(reset).isSubset(of:scope),
                  activity.allSatisfy({scope.contains($0.space)}) else {throw CarryIssue.unconfirmed}
            let replaceActivity=Set(reset)
            let previous=Dictionary(grouping:existing.activity,by:\.space)
            let additions=Dictionary(grouping:activity,by:\.space)
            var events:[ActivityEvent]=[]
            for space in spaces {
                let first=additions[space.id] ?? []
                let kept=replaceActivity.contains(space.id) ? []:previous[space.id] ?? []
                let ids=Set(first.map(\.id))
                guard ids.count==first.count,first.count<=30 else {throw CarryIssue.unconfirmed}
                events.append(contentsOf:(first+kept.filter{!ids.contains($0.id)}).prefix(30))
            }
            existing.activity=events
            library=existing
        }
        return Account(version:old.version,owner:owner,name:library.profile?.values.displayName ?? old.name,device:device,identity:old.identity,cursor:cursor,
            devices:devices,spaces:spaces,notes:notes+originals,reviews:replace?.reviews ?? old.reviews,worker:replace?.worker ?? old.worker,
            library:library,offlineUntil:offlineUntil,syncTag:tag)
    }
}

extension SyncLedger {
    mutating func count(_ kind:String,_ bytes:TrafficBytes) {
        var row=traffic[kind] ?? TrafficBytes()
        row.sent+=bytes.sent;row.received+=bytes.received
        row.payloadSent+=bytes.payloadSent;row.payloadReceived+=bytes.payloadReceived
        traffic[kind]=row
    }
}

struct ForegroundCheck:Encodable {
    let action="watchChanges"
    let device,cursor:String
}
