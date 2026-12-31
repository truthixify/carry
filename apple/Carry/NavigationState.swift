import Foundation

enum Landing { case notes,today,spaces }

struct ProjectLocation:Codable, Equatable {
    let note:String
    let document:Bool
}

extension Notebook {
    func destination(of id:String)->String? {
        if let local=draft(id), let accepted=note(id),local.write.space != accepted.space {return nil}
        return draft(id)?.write.space ?? note(id)?.space
    }

    mutating func rememberLocation() {
        guard let selected,let space=destination(of:selected),
              account?.spaces.contains(where:{$0.id==space}) == true else {return}
        let entry=ProjectLocation(note:selected,document:openDocument==selected)
        if projectLocations?[space]==entry {return}
        if projectLocations==nil {projectLocations=[:]}
        projectLocations?[space]=entry
    }

    mutating func pruneLocations() {
        readingPositions=readingPositions?.filter {
            $0.value.owner==owner && destination(of:$0.key)==$0.value.space
        }
        guard let prior=projectLocations else {return}
        let available=Set(account?.spaces.map(\.id) ?? [])
        projectLocations=prior.filter { available.contains($0.key) && destination(of:$0.value.note)==$0.key }
    }

    func location(in space:String)->ProjectLocation? {
        guard account?.spaces.contains(where:{$0.id==space}) == true else {return nil}
        if let point=projectLocations?[space],destination(of:point.note)==space {return point}
        if let draft=drafts.first(where:{$0.write.space==space && destination(of:$0.id)==space}) {
            return ProjectLocation(note:draft.id,document:false)
        }
        guard let n=account?.notes.first(where:{$0.space==space && destination(of:$0.id)==space}) else {return nil}
        return ProjectLocation(note:n.id,document:false)
    }

    @discardableResult mutating func resume(space:String)->Bool {
        rememberLocation()
        guard let point=location(in:space) else {return false}
        selected=point.note
        openDocument=point.document ? point.note:nil
        return true
    }
}

// Only opaque identifiers travel in a link. Opening a link never uses a cached
// excerpt, and never changes accounts to fit the supplied destination.
struct CarryRoute:Equatable,Codable {
    enum Kind:String,Codable {case note,comment,decision,review}
    let owner,space,id:String
    let kind:Kind
    let comment:String?

    init?(owner:String,space:String,kind:Kind,id:String,comment:String?=nil) {
        guard [owner,space,id].allSatisfy({UUID(uuidString:$0) != nil}),
              (kind == .comment) == (comment != nil),
              comment.map({UUID(uuidString:$0) != nil}) ?? true else {return nil}
        self.owner=owner
        self.space=space
        self.kind=kind
        self.id=id
        self.comment=comment
    }
    init?(_ url:URL,scheme:String) {
        guard !scheme.isEmpty,let parts=URLComponents(url:url,resolvingAgainstBaseURL:false),
              parts.scheme==scheme,parts.host=="open",parts.user==nil,parts.password==nil,
              parts.port==nil,parts.query==nil,parts.fragment==nil else {return nil}
        let ids=parts.percentEncodedPath.components(separatedBy:"/")
        guard ids.first=="",ids.count==5 || ids.count==6,let kind=Kind(rawValue:ids[3]) else {return nil}
        self.init(owner:ids[1],space:ids[2],kind:kind,id:ids[4],comment:ids.count==6 ? ids[5]:nil)
    }
    func url(scheme:String)->URL? {
        let fields=[owner,space,kind.rawValue,id]+(comment.map{[$0]} ?? [])
        return URL(string:scheme+"://open/"+fields.joined(separator:"/"))
    }
    func allows(_ snapshot:Account)->Bool {
        guard owner==snapshot.owner,snapshot.spaces.contains(where:{$0.id==space}) else {return false}
        switch kind {
        case .note,.comment:
            return snapshot.notes.contains{$0.id==id && $0.space==space}
        case .decision:
            return snapshot.library?.decisions?.contains{$0.id==id && $0.owner==owner && $0.space==space} == true
        case .review:
            return snapshot.reviews.contains{$0.id==id && $0.write.space==space && $0.write.owner==owner}
        }
    }
}

struct RouteAttempt:Equatable {
    let route:CarryRoute?
    var office:String?
    let owner:String?
    let active,available:Bool
}

extension Notebook {
    var noteLink:URL? {
        guard let account,let current,local==nil else {return nil}
        return CarryRoute(owner:account.owner,space:current.space,kind:.note,id:current.id)?.url(scheme:Service.callback)
    }
}
