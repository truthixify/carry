import Foundation

struct SourceSpot:Codable,Equatable {
    let file,revision:String
    let part,start,end:Int
    var fields:SectionBlock {["file":.string(file),"revision":.string(revision),"part":.int(part),"start":.int(start),"end":.int(end)]}
}
struct Phrase:Decodable {
    let before,match,after:String
}
struct FoundPassage:Decodable {
    let source:SourceSpot
    let state,access,reason:String
    var title:String?
    var location:String?
    var excerpt:Phrase?
    enum CodingKeys:String,CodingKey {case source,state,access,reason,title,location="where",excerpt}
}
struct SearchHit:Decodable {
    let space,project,kind,title,location:String
    let archived:Bool
    let at:Int64
    var note,block,task,thread,file,fileRevision,message:String?
    var threadVersion:Int?
    var revision,start,end:Int?
    var source:SourceSpot?
    let excerpt:Phrase
    enum CodingKeys:String,CodingKey {case space,project,kind,title,location="where",archived,at,note,block,task,thread,file,fileRevision,message,threadVersion,revision,start,end,source,excerpt}
}
struct SearchResults:Decodable {
    struct Notice:Decodable {let space,title,reason:String}
    let hits:[SearchHit]
    let more:Bool
    let notices:[Notice]
}
struct PlacePosition:Codable {
    let note:String
    let revision:Int
    let block:String
    let start,end:Int
    var source:SourceSpot?
    var task:String?
    var question:[String:String]?
    let activity,next:String
}
struct SavedPlace:Codable,Identifiable {
    let id,space,device,project,state,reason:String
    let at:Int64
    var title,section,task,question:String?
    var position:PlacePosition?
}
struct ReturnPoint:Decodable {
    let checkpoint:SavedPlace
    var passage:FoundPassage?
    var excerpt:Phrase?
}
struct FindCall:WorkspaceCall,Equatable {
    var action="searchWorkspace"
    var owner:String?
    var operation:String?
    var query:String
    var kind="all"
    var scope="active"
    var spaces:[String]?
    var from,until:Int64?
    var skip=0
}
struct PlaceCall:WorkspaceCall {
    let action:String
    var owner,operation:String?
    let space:String
    var previous,checkpoint:String?
    var position:PlacePosition?
    var source:SourceSpot?
}
struct CaptureBody:Codable {
    let kind,text:String
    var url:String?
    var original:Original?
    var sheet:InkPage?
    struct Original:Codable {
        let name:String
        let bytes:Int
        let data:Data
        var sha256,charset:String?
    }
    var supported:Bool {
        guard text.utf16.count<=100_000 else {return false}
        switch kind {
        case "text":return !text.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty
        case "link":
            guard let url,url.utf16.count<=2048,let parts=URLComponents(string:url) else {return false}
            return ["http","https"].contains(parts.scheme?.lowercased() ?? "") && parts.host?.isEmpty==false && parts.user==nil && parts.password==nil
        case "file":
            guard let original else {return false}
            return (1...PickedSource.limit).contains(original.bytes) && original.data.count==original.bytes
        case "ink": return sheet?.preview.isEmpty==false && sheet?.drawing.isEmpty==false
        default:return false
        }
    }
}
struct CaptureMeta:Codable,Identifiable {
    let id,title,kind,origin,device:String
    let capturedAt,receivedAt:Int64
    var name,note,space,task:String?
}
struct ClipViewData:Decodable {
    let meta:CaptureMeta
    let body:CaptureBody
}
struct ClipCall:WorkspaceCall,Codable {
    var action="clip"
    var owner,operation:String?
    var clip:String
    var command:Command?
    struct Command:Codable {
        let kind:String
        var title:String?
        var capturedAt:Int64?
        var origin,space,task:String?
        var body:CaptureBody?
    }
}
struct QueuedClip:Codable,Identifiable {
    var device:String
    var call:ClipCall
    var problem:String?
    var id:String {call.clip}
    var title:String {
        if let name=call.command?.title,!name.isEmpty {return name}
        if let body=call.command?.body {return body.original?.name ?? body.url ?? (body.text.isEmpty ? "Handwritten note":String(body.text.prefix(100)))}
        return "Capture"
    }
    func valid(for owner:String?)->Bool {
        guard let owner,call.owner==owner,call.action=="clip",let operation=call.operation,UUID(uuidString:operation) != nil,
              UUID(uuidString:id) != nil,let c=call.command,c.kind=="capture",c.origin != nil,
              let title=c.title,title.utf16.count<=200,(c.capturedAt ?? 0)>0,c.body?.supported==true else {return false}
        return true
    }
    init(account:Account,title:String,origin:String,body:CaptureBody,space:String?,task:String?=nil) {
        device=account.device
        call=ClipCall(owner:account.owner,operation:newID(),clip:newID(),command:.init(kind:"capture",title:title,
            capturedAt:Int64(Date().timeIntervalSince1970*1000),origin:origin,space:space,task:task,body:body))
    }
}
extension Notebook {
    var clips:[QueuedClip] {localCaptures ?? []}
    var validClips:Bool {
        Set(clips.map(\.id)).count==clips.count && clips.allSatisfy{$0.valid(for:account?.owner)}
    }
    var retryableClip:QueuedClip? {clips.first{$0.device==account?.device && $0.problem==nil && $0.valid(for:account?.owner)}}
    mutating func acceptClip(_ queued:QueuedClip,reply:Reply) throws {
        guard let a=account,queued.valid(for:a.owner),clips.contains(where:{$0.call.operation==queued.call.operation && $0.id==queued.id}),
              reply.receipt?.operation==queued.call.operation,reply.receipt?.clip==queued.id,let info=reply.data,
              info.device==a.device,info.owner==a.owner else {throw CarryIssue.unconfirmed}
        guard let record=delivery(queued),let receipt=reply.receipt else {throw CarryIssue.unconfirmed}
        try accept(info)
        try ledger.accept(record,receipt)
        localCaptures?.removeAll{$0.id==queued.id}
    }
    mutating func openSection(note:String,revision:Int?,block:String?,start:Int?,end:Int?) throws {
        guard let saved=self.note(note),revision==nil || saved.revision==revision else {
            throw CarryIssue.service("changed","This note changed. Refresh to see the current version.")
        }
        if let block,let start,let end {
            guard draft(note)==nil else {
                throw CarryIssue.service("draft","There is a local draft here. Save or review it before following this passage.")
            }
            guard let target=saved.textBlock(block),start>=0,start<=end,end<=target.text.utf16.count else {throw CarryIssue.unconfirmed}
            let selection=Selection(start:start,length:end-start)
            if documentCursor==nil {documentCursor=[:]}
            documentCursor?[note]=SectionCursor(block:block,selection:selection)
            if saved.textBlock()?.id==block {selections[note]=selection}
        }
        selected=note
        openDocument=block==nil ? nil:note
        if block != nil {setWriting(false)}
    }
}
