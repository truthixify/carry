import Foundation

struct ToolAnchor:Codable,Equatable,Identifiable {
    let note:String
    let revision:Int
    var id:String {note}
    init(_ n:Note) {note=n.id;revision=n.revision}
}
struct ToolChange:Codable,Equatable,Identifiable {
    let id:String
    var before,after:ToolRow?
    var prior,next:ToolReport.Line?
}
struct ToolEvent:Codable,Equatable,Identifiable {
    let version:Int
    let kind,author,device,label,operation:String
    let at:Int64
    let reason:String
    let schema,rule:Int
    let effective,zone,state:String
    let retroactive:Bool
    var reverseOf:Int?
    let rows:[ToolChange]
    var previous:Value?
    var oldSources:[ToolAnchor]?
    let before,after:[ToolReport.Total]
    var id:Int {version}
}
struct SavedTool:Codable,Equatable,Identifiable {
    let id,space,state:String
    let version,schema,rule:Int
    let sources:[ToolAnchor]
    let book:ToolBook
    let report:ToolReport
    let history:[ToolEvent]
    var changed:Bool?
    var label:String {
        switch state {
        case "preview":return "Preview"
        case "active":return "Active"
        case "paused":return "Paused"
        case "detached":return "Plain note"
        default:return "Unavailable"
        }
    }
    func current(_ b:Notebook)->Bool {
        changed != true && sources.allSatisfy {b.note($0.note)?.revision==$0.revision && b.draft($0.note)==nil}
    }
    func reversing(_ event:ToolEvent)throws->ToolBook {
        guard history.contains(event),!history.contains(where:{$0.reverseOf==event.version}),
              event.kind != "schema" || event.schema==schema else {
            throw ToolIssue(message:"A later change depends on these controls. Check the current version.")
        }
        return try ToolRuntime.book(.init(op:"reverse",book:book,event:event))
    }
}

// Preserve unfamiliar snapshots without forcing the whole workspace to
// decode a newer format or writing an incomplete tool back on the next sync.
enum ToolEnvelope:Codable {
    case saved(SavedTool)
    case newer(Value)

    init(from decoder:Decoder)throws {
        let item=try decoder.singleValueContainer()
        if let tool=try? item.decode(SavedTool.self),tool.book.format==1,
           ["preview","active","paused","detached"].contains(tool.state) {
            self = .saved(tool)
        } else {self = .newer(try item.decode(Value.self))}
    }
    func encode(to encoder:Encoder)throws {
        var item=encoder.singleValueContainer()
        switch self {
        case .newer(let v):try item.encode(v)
        case .saved(let b):try item.encode(b)
        }
    }
    var saved:SavedTool? {if case let .saved(t)=self {return t};return nil}
}

extension ToolBook {
    func revise(from day:String,formulas:[String:String],retroactive:Bool)throws->ToolBook {
        let policy=ToolPolicy(version:rule+1,from:day,formulas:formulas)
        return try ToolRuntime.book(.init(op:"revise",book:self,policy:policy,retroactive:retroactive))
    }
    func differences(from original:ToolBook?,was:ToolReport?,now:ToolReport)->[ToolChange] {
        var ids=original?.rows.map(\.id) ?? []
        ids += rows.map(\.id).filter{!ids.contains($0)}
        return ids.compactMap{id in
            let before=original?.row(id),after=row(id),previous=was?.row(id),next=now.row(id)
            guard before != after || previous != next else {return nil}
            return ToolChange(id:id,before:before,after:after,prior:previous,next:next)
        }
    }
    func updating(_ record:ToolRow,adding:Bool)throws->ToolBook {
        var result=self,row=record
        if adding {
            guard self.row(row.id)==nil else {throw CarryIssue.unconfirmed}
            row.rule=policy(on:row.day);row.version=1
            result.rows.append(row)
        } else {
            guard let i=rows.firstIndex(where:{$0.id==row.id}),rows[i].version==row.version else {throw CarryIssue.unconfirmed}
            if row.day != rows[i].day {row.rule=policy(on:row.day)}
            row.version+=1
            result.rows[i]=row
        }
        return result
    }
}
struct ToolCall:Codable,Equatable,WorkspaceCall {
    var action="tool"
    var owner,operation:String?
    let device,space,tool:String
    let version,rule:Int
    let kind:String
    let sources:[ToolAnchor]
    let book:ToolBook
    let expected:ToolReport
    let reason:String
    var retroactive:Bool?
    var reverseOf:Int?
}
extension ToolCall {
    func currentSources(_ book:Notebook)->Bool {
        ["pause","reject","detach"].contains(kind) ||
        sources.allSatisfy{book.note($0.note)?.revision==$0.revision && book.draft($0.note)==nil}
    }
}
struct ToolPost:Codable,Equatable,Identifiable {
    let id:String
    var call:ToolCall
    var base:ToolBook?
    var problem:String?
}
struct ToolPreview:Identifiable,Equatable {
    let id=newID()
    let before:SavedTool?
    let post:ToolPost
    let changes:[ToolChange]
    var call:ToolCall {post.call}
    var book:ToolBook {call.book}
    var report:ToolReport {call.expected}
}
extension Notebook {
    var tools:[SavedTool] {account?.library?.tools?.compactMap(\.saved) ?? []}
    var toolQueue:[ToolPost] {
        get {toolStore ?? []}
        set {toolStore=newValue.isEmpty ? nil:newValue}
    }
    var validToolStore:Bool {
        let posts=toolQueue
        guard Set(posts.map(\.id)).count==posts.count,
              Set(posts.map(\.call.tool)).count==posts.count else {return false}
        return posts.allSatisfy{post in
            let c=post.call
            return c.owner==account?.owner && c.operation==post.id && c.action=="tool" &&
                UUID(uuidString:post.id) != nil && UUID(uuidString:c.tool) != nil &&
                UUID(uuidString:c.device) != nil && !c.sources.isEmpty
        }
    }
    func toolAccess(_ space:String,sources:[ToolAnchor],now:Date=Date())->Bool {
        guard let a=account,(a.offlineUntil ?? 0)>now.alertMS,a.spaces.contains(where:{$0.id==space}),
              !sources.isEmpty else {return false}
        return sources.allSatisfy{note($0.note)?.space==space}
    }
    func tool(_ id:String?)->SavedTool? {
        tools.first{$0.id==id && toolAccess($0.space,sources:$0.sources)}
    }
    func planTool(_ kind:String,reason:String,current:SavedTool?=nil,book candidate:ToolBook?=nil,space project:String?=nil,
                  sources selection:[ToolAnchor]?=nil,retroactive:Bool=false,reverseOf:Int?=nil)throws->ToolPreview {
        guard let account,let space=current?.space ?? project,let sources=selection ?? current?.sources,
              toolAccess(space,sources:sources),let next=candidate ?? current?.book else {throw CarryIssue.wrongAccount}
        if let current {
            guard current==tool(current.id),!toolQueue.contains(where:{$0.call.tool==current.id && $0.problem==nil}) else {
                throw ToolIssue(message:"Check the latest version in Sync before changing this tool.")
            }
        }
        if !["pause","detach","reject"].contains(kind) {
            guard sources.allSatisfy({note($0.note)?.revision==$0.revision && draft($0.note)==nil}) else {
                throw ToolIssue(message:"Save the latest note and review its mapping before continuing.")
            }
        }
        let review=["preview","import","edit","activate","policy","schema"].contains(kind)
        let output=try ToolRuntime.report(next,review:review)
        let changes=next.differences(from:current?.book,was:current?.report,now:output)
        try next.validateChanges(changes)
        guard !reason.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty,reason.utf16.count<=240 else {
            throw ToolIssue(message:"Give the change a short reason of up to 240 characters.")
        }
        let id=newID()
        let call=ToolCall(owner:owner,operation:id,device:account.device,space:space,tool:current?.id ?? newID(),
            version:current?.version ?? 0,rule:current?.rule ?? 0,kind:kind,sources:sources,book:next,
            expected:output,reason:reason,retroactive:retroactive ? true:nil,reverseOf:reverseOf)
        return ToolPreview(before:current,post:ToolPost(id:id,call:call,base:current?.book),changes:changes)
    }
    mutating func queueTool(_ preview:ToolPreview,replacing prior:ToolPost?=nil)throws {
        let c=preview.call
        guard c.owner==owner,c.device==account?.device,toolAccess(c.space,sources:c.sources),
              preview.before==tool(c.tool),c.operation==preview.post.id else {throw CarryIssue.unconfirmed}
        guard c.currentSources(self) else {
            throw ToolIssue(message:"This note changed while you were reviewing it. Compare the current version first.")
        }
        if let prior {
            guard prior.problem != nil,prior.call.tool==c.tool,toolQueue.contains(prior) else {throw CarryIssue.unconfirmed}
            toolQueue.removeAll{$0.id==prior.id}
        }
        guard !toolQueue.contains(where:{$0.call.tool==c.tool}) else {
            throw ToolIssue(message:"A change is already waiting for this tool. Open Sync to review it.")
        }
        toolQueue.append(preview.post)
    }
    mutating func acceptTool(_ post:ToolPost,reply:Reply)throws {
        let c=post.call
        guard let data=reply.data,let receipt=reply.receipt,let i=toolQueue.firstIndex(of:post),
              data.owner==c.owner,data.device==c.device,c.owner==owner,account?.device==c.device,
              receipt.operation==post.id,receipt.space==c.space,receipt.tool==c.tool,
              receipt.toolVersion==c.version+1 else {throw CarryIssue.unconfirmed}
        let received=data.library?.tools?.compactMap(\.saved).first(where:{$0.id==c.tool})
        if c.kind=="reject" {
            guard received==nil else {throw CarryIssue.unconfirmed}
        } else {
            guard let t=received,t.space==c.space,t.version>=c.version+1,
                  t.history.contains(where:{$0.operation==post.id && $0.version==c.version+1 && $0.device==c.device}),
                  t.version>c.version+1 || (t.book==c.book && t.report==c.expected) else {throw CarryIssue.unconfirmed}
        }
        try accept(data)
        toolQueue.remove(at:i)
    }
}
extension Desk {
    func openTools(space:String?=nil,note:String?=nil,id:String?=nil,request:String?=nil,block:String?=nil) {
        guard !locked,account != nil else {return}
        toolSpace=space ?? book.tool(id)?.space ?? self.space?.id ?? account?.spaces.first?.id
        toolNote=note;toolBlock=block;toolSelection=id;toolRequest=request;panel = .tools
    }
    func keepToolDraft(_ draft:ToolDraft)->Bool {
        guard !locked,book.toolAccess(draft.space,sources:draft.sources) else {return false}
        return changeBook{b in
            var copies=(b.toolDrafts ?? []).filter{$0.id != draft.id}
            copies.insert(draft,at:0)
            b.toolDrafts=copies
        }
    }
    @discardableResult func submitTool(_ preview:ToolPreview,replacing prior:ToolPost?=nil)->Bool {
        guard changeBook({try $0.queueTool(preview,replacing:prior)}) else {return false}
        Task {await refresh()}
        return true
    }
}
