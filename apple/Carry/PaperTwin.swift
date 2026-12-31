import Foundation

struct PaperShelf:Codable {
    var pages:[PrintPage]=[]
    var scans:[PaperScan]=[]
}
struct PrintRow:Codable,Identifiable,Equatable {
    let task,title:String
    var due,note:String?
    let done:Bool
    let revision,schedule:Int
    var generation:Int?
    var id:String {task}
}
struct PrintPage:Codable,Identifiable,Equatable {
    let id,batch,space,day:String
    let edition,number,total:Int
    let at:Int64
    let rows:[PrintRow]
    var title:String {day+" · v\(edition) · \(number)/\(total)"}
    var code:String {String(id.prefix(8)).uppercased()}
    var valid:Bool {
        UUID(uuidString:id) != nil && number>0 && number<=total && edition>0 &&
        (1...8).contains(rows.count) && Set(rows.map(\.task)).count==rows.count &&
        rows.allSatisfy{!$0.done && $0.revision>0}
    }
}
struct PaperScan:Codable,Identifiable {
    struct Row:Codable,Identifiable {
        let index:Int
        let seen,state,reason,choice:String
        let confidence:Int
        var current,schedule:Int?
        var title:String?
        var byHand,outdated:Bool?
        var id:Int {index}
        var canReview:Bool {["review","blank","ignored","undone"].contains(state) && current != nil && title != nil}
    }
    struct Addition:Codable,Identifiable {
        let task,title:String
        var suggestion:Int?
        var id:String {task}
    }
    struct Change:Codable,Identifiable {
        let at:Int64
        let operation,label:String
        var index:Int?
        var task:String?
        var id:String {operation}
    }
    let id,space,file,revision,digest,mapping:String
    let at:Int64
    let version:Int
    var page:String?
    let rows:[Row]
    let suggestions:[String]
    let added:[Addition]
    let history:[Change]
    var completed:Int {rows.filter{$0.state=="completed"}.count}
    var unsure:Int {rows.filter{$0.state=="review"}.count}
}

struct PaperReading:Equatable,Identifiable {
    let index:Int
    let seen:String
    let confidence:Int
    var choice:String
    var id:Int {index}
    init(_ index:Int,seen:String,confidence:Int,matched:Bool) {
        self.index=index;self.seen=seen;self.confidence=confidence
        choice=matched && seen=="tick" && confidence>=900 ? "accept":seen=="blank" ? "skip":"review"
    }
    var fields:Value {
        .object(["index":.int(index),"seen":.string(seen),"confidence":.int(confidence),"choice":.string(choice)])
    }
}

struct PaperCall:WorkspaceCall,Codable,Equatable {
    var action="paper"
    var owner,operation:String?
    let space:String
    let command:SectionBlock
}
struct PaperPost:Codable,Identifiable,Equatable {
    let id:String
    var device:String
    let call:PaperCall
    var original:DeviceInbox.Item?
    var uploaded=false
    var problem:String?
    var target:String {call.command["scan"]?.string ?? call.command["batch"]?.string ?? ""}
    var version:Int {call.command["version"]?.integer ?? 0}
    var file:String {call.command["file"]?.string ?? ""}
    var needsPhoto:Bool {original != nil && !uploaded}
}
extension Notebook {
    var paperShelf:PaperShelf {account?.library?.paper ?? PaperShelf()}
    var paperQueue:[PaperPost] {
        get {paperStore ?? []}
        set {paperStore=newValue.isEmpty ? nil:newValue}
    }
    func paperTasks(_ space:String)->[ProjectTask] {
        guard let p=account?.spaces.first(where:{$0.id==space}) else {return []}
        return p.details.tasks.filter{!$0.done && ($0.note==nil || note($0.note)?.space==space)}
    }
    func paperAvailable(_ space:String,now:Date=Date())->Bool {
        (account?.offlineUntil ?? 0)>now.alertMS && account?.spaces.contains{$0.id==space}==true
    }
    @discardableResult mutating func queuePaper(_ space:String,_ command:SectionBlock,original:DeviceInbox.Item?=nil)throws->String {
        let id=newID()
        guard let a=account,paperAvailable(space) else {throw CarryIssue.wrongAccount}
        let call=PaperCall(owner:a.owner,operation:id,space:space,command:command)
        let item=PaperPost(id:id,device:a.device,call:call,original:original)
        guard UUID(uuidString:item.target) != nil,!paperQueue.contains(where:{$0.target==item.target}) else {
            throw CarryIssue.service("paper","Another change to this scan is waiting. Check Sync.")
        }
        switch command.kind {
        case "issue":
            let tasks=command["tasks"]?.array.compactMap(\.string) ?? []
            guard command["cursor"]?.string==a.cursor,canPrintTasks(space),
                  Calendar.civil.fromDay(command["day"]?.string ?? "") != nil,
                  (1...1000).contains(tasks.count),tasks.count==command["tasks"]?.array.count,Set(tasks).count==tasks.count,
                  Set(tasks).isSubset(of:Set(paperTasks(space).map(\.id))) else {throw CarryIssue.unconfirmed}
        case "scan":
            guard let original,original.sha256==command["digest"]?.string,UUID(uuidString:item.file) != nil,
                  command["revision"]?.string=="1" else {throw CarryIssue.unconfirmed}
            let duplicate=paperQueue.contains{$0.call.space==space && $0.original?.sha256==original.sha256}
            guard !duplicate,!paperShelf.scans.contains(where:{$0.space==space && $0.digest==original.sha256}) else {
                throw CarryIssue.service("already_scanned","That photo is already here. Open its comparison to change a mark.")
            }
            if let page=command["page"]?.string {
                guard let known=paperShelf.pages.first(where:{$0.id==page && $0.space==space}),known.valid,
                      command["marks"]?.array.count==known.rows.count else {throw CarryIssue.unconfirmed}
            } else if command["mapping"]?.string != "notebook" || command["marks"]?.array.isEmpty != true {throw CarryIssue.unconfirmed}
        case "resolve","undo","recheck","add":
            guard paperShelf.scans.contains(where:{$0.id==item.target && $0.space==space && $0.version==item.version}) else {
                throw CarryIssue.service("changed","This comparison changed. Reopen it before deciding.")
            }
        default:throw CarryIssue.unconfirmed
        }
        paperQueue.append(item)
        return item.target
    }
    mutating func acceptPaper(_ post:PaperPost,_ reply:Reply,upload:Bool)throws {
        let call=post.call
        guard let a=account,let data=reply.data,let receipt=reply.receipt,call.owner==a.owner,post.device==a.device,
              data.owner==a.owner,data.device==a.device,let i=paperQueue.firstIndex(of:post) else {throw CarryIssue.unconfirmed}
        if upload {
            guard let original=post.original,receipt.operation==original.id,post.needsPhoto,
                  receipt.file==post.file,receipt.fileRevision=="1",
                  data.library?.files?.contains(where:{$0.file==post.file && $0.space==call.space && $0.digest==original.sha256 && $0.kind=="photo"})==true
            else {throw CarryIssue.unconfirmed}
            try accept(data);paperQueue[i].uploaded=true
        } else {
            guard receipt.operation==post.id,receipt.space==call.space,!post.needsPhoto else {throw CarryIssue.unconfirmed}
            if call.command.kind=="issue" {
                guard receipt.pageBatch==post.target,data.library?.paper?.registered(call)==true
                else {throw CarryIssue.unconfirmed}
            } else {
                guard receipt.paperScan==post.target,receipt.paperVersion==post.version+1,
                      data.library?.paper?.scans.contains(where:{$0.space==call.space && $0.id==post.target && $0.version>=post.version+1})==true
                else {throw CarryIssue.unconfirmed}
            }
            try accept(data);paperQueue.remove(at:i)
        }
    }
}
extension Desk {
    var paperPhotos:DeviceInbox {DeviceInbox(session:session,root:files.directory.appending(path:"Paper"))}
    func openPaper(_ project:String?=nil) {
        guard !locked,account != nil else {return}
        paperSpace=project ?? space?.id ?? account?.spaces.first?.id
        panel = .paper
    }
    @discardableResult func submitPaper(_ space:String,_ command:SectionBlock,original:DeviceInbox.Item?=nil)->String? {
        var id:String?
        guard changeBook({b in id=try b.queuePaper(space,command,original:original)}) else {return nil}
        Task {await refresh()}
        return id
    }
    func keepScan(space:String,id:String,file:String,bytes:Data,name:String,page:PrintPage?,automatic:Bool,
                  readings:[PaperReading],suggestions:[String])throws {
        guard let a=account,session?.owner==a.owner,!locked,book.paperAvailable(space),stored,
              page==nil || (page?.space==space && book.paperShelf.pages.contains(where:{$0==page})) else {throw CarryIssue.wrongAccount}
        let digest=bytes.sha256
        guard !book.paperQueue.contains(where:{$0.call.space==space && $0.original?.sha256==digest}),
              !book.paperShelf.scans.contains(where:{$0.space==space && $0.digest==digest}) else {
            throw CarryIssue.service("already_scanned","That photo has already been saved. Open the earlier comparison to review it.")
        }
        var c:SectionBlock=["kind":.string("scan"),"scan":.string(id),"file":.string(file),"revision":.string("1"),
            "digest":.string(digest),"marks":.list(readings.map(\.fields)),"suggestions":.strings(suggestions),
            "mapping":.string(page==nil ? "notebook":automatic ? "markers":"manual")]
        if let page {c["page"] = .string(page.id)}
        let original=try paperPhotos.keep(PickedSource(name:name,bytes:bytes),origin:"camera")
        if submitPaper(space,c,original:original)==nil {
            try paperPhotos.discard(original)
            throw CarryIssue.storage
        }
    }
}
