import Foundation

struct DeliveryEntry:Codable,Identifiable {
    let id:String
    let owner:String
    let kind:String
    var device:String
    var space:String?
    var target:String?
    var base:Int?
    var references:[String]=[]
    var dependencies:[String]=[]
    var attempts=0
    var firstAttempt:Date?
    var offset=0
    var total=0
    var expires:Int64?
    var uploadBytes=0
    var downloadBytes=0
    var retry:Date?
    var held=false
    var retryAllowed:Bool?
    var failureCode:String?
    var issue:String?
    var confirmed:Receipt?
    var changed=Date()
    func automatic(_ now:Date=Date())->Bool {
        confirmed==nil && !held && (retry==nil || retry!<=now)
    }
    mutating func begin(_ from:String,now:Date=Date()) {
        device=from
        if firstAttempt==nil {firstAttempt=now}
        attempts+=1;changed=now
        retry=nil;held=false;issue=nil;retryAllowed=nil;failureCode=nil
    }
    mutating func account(_ bytes:TrafficBytes){
        uploadBytes+=max(bytes.sent,bytes.payloadSent)
        downloadBytes+=max(bytes.received,bytes.payloadReceived)
    }
    mutating func failed(_ error:Error,now:Date=Date()) {
        changed=now
        failureCode=SyncProblem(error).rawValue
        let temporary:Bool
        switch error {
        case is CancellationError,is URLError,CarryIssue.offline,CarryIssue.unconfirmed:
            temporary=true
            issue="Waiting to confirm receipt. The original is still here."
        case let CarryIssue.service(code,reason):
            temporary=["unavailable_service","busy","server","upload_expired","interrupted","retry","sync_limit"].contains(code)
            issue=reason
        default:
            temporary=false;issue="Check the local copy before retrying."
        }
        retryAllowed=temporary
        held = !temporary || attempts>=5
        retry=held ? nil:now.addingTimeInterval([2,8,30,120][min(3,max(0,attempts-1))])
    }
}

struct SyncLedger:Codable {
    let owner:String
    var entries:[String:DeliveryEntry]=[:]
    var unmetered=false
    var offer:SyncOffer?
    var lastAccepted:Int64?
    var lastCheck:Date?
    var traffic:[String:TrafficBytes]=[:]
    func valid(_ account:Account?)->Bool {
        guard owner==account?.owner else {return false}
        return entries.allSatisfy{key,entry in
            key==entry.id && entry.owner==owner && UUID(uuidString:key) != nil &&
            (entry.confirmed==nil || entry.confirmed?.operation==key) && entry.offset>=0 &&
            entry.total>=entry.offset && entry.attempts>=0
        }
    }
    mutating func accept(_ entry:DeliveryEntry,_ receipt:Receipt)throws {
        guard owner==entry.owner,receipt.operation==entry.id else {throw CarryIssue.unconfirmed}
        var value=entry
        value.changed=Date();value.confirmed=receipt;value.retry=nil;value.held=false;value.issue=nil;value.retryAllowed=nil;value.failureCode=nil
        value.offset=value.total
        entries[value.id]=value
        if let time=receipt.at {lastAccepted=max(lastAccepted ?? 0,time)}
        let history=entries.values.filter{$0.confirmed != nil}.sorted{$0.changed>$1.changed}
        for item in history.dropFirst(100) {entries.removeValue(forKey:item.id)}
    }
}

extension Account {
    func canReplace(_ previous:Account?)->Bool {
        guard let previous else {return true}
        guard owner==previous.owner else {return false}
        let old=previous.cursor.split(separator:"."),new=cursor.split(separator:".")
        if old.count==2,new.count==2,old[0]==new[0],let a=Int(old[1]),let b=Int(new[1]) {return b>=a}
        return true
    }
}

extension Notebook {
    var ledger:SyncLedger {
        get {syncLog ?? SyncLedger(owner:owner)}
        set {syncLog=newValue}
    }
    func delivery(_ write:Write)->DeliveryEntry {
        var item=ledger.entries[write.operation] ?? DeliveryEntry(id:write.operation,owner:owner,kind:"Note",
            device:draft(write.note)?.queuedBy ?? "",space:write.space,target:write.note,base:write.base)
        let refs=(write.blocks ?? note(write.note)?.blocks ?? []).compactMap{block->String? in
            if let file=block.sourceReference {return file.id}
            if let evidence=block["evidence"]?.object,let id=evidence["file"]?.string,let rev=evidence["revision"]?.string {return id+"@"+rev}
            return nil
        }
        item.references=Array(Set(refs)).sorted()
        return item
    }
    func delivery(_ item:QueuedClip)->DeliveryEntry? {
        guard item.valid(for:owner),let key=item.call.operation else {return nil}
        return ledger.entries[key] ?? DeliveryEntry(id:key,owner:owner,kind:"Capture",device:item.device,
            space:item.call.command?.space,target:item.id,total:item.call.command?.body?.original?.bytes ?? 0)
    }
    var eligibleClips:[QueuedClip] {
        clips.filter{$0.device==account?.device && $0.problem==nil && delivery($0)?.automatic()==true}
    }
    var activeChanges:[DeliveryEntry] {
        guard let account else {return []}
        var values=drafts.compactMap{$0.pending}.map{delivery($0)}+clips.compactMap{delivery($0)}
        var prior:[String:String]=[:]
        for event in agenda.queue {
            values.append(DeliveryEntry(id:event.id,owner:owner,kind:"Calendar",device:event.device,space:event.projected.space,
                target:event.projected.id,base:event.projected.version-1,dependencies:prior[event.projected.id].map{[$0]} ?? [],
                held:event.problem != nil,issue:event.problem))
            prior[event.projected.id]=event.id
        }
        for timer in focus.waiting {
            let related=agenda.queue.filter{$0.projected.id==timer.call.command.program?.entry}
            values.append(DeliveryEntry(id:timer.id,owner:owner,kind:"Focus",device:timer.device,space:timer.call.command.program?.space,
                target:timer.call.id,base:timer.call.version,dependencies:related.map(\.id)+(prior[timer.call.id].map{[$0]} ?? []),
                held:timer.problem != nil,issue:timer.problem))
            prior[timer.call.id]=timer.id
        }
        for item in toolQueue {
            values.append(DeliveryEntry(id:item.id,owner:owner,kind:"Switchbook",device:item.call.device,space:item.call.space,
                target:item.call.tool,base:item.call.version,held:item.problem != nil,issue:item.problem))
        }
        for item in paperQueue {
            if let photo=item.original,item.needsPhoto {
                values.append(DeliveryEntry(id:photo.id,owner:owner,kind:"Paper photo",device:item.device,space:item.call.space,
                    target:item.target,total:photo.bytes,held:item.problem != nil,issue:item.problem))
            }
            values.append(DeliveryEntry(id:item.id,owner:owner,kind:"Paper Twin",device:item.device,space:item.call.space,
                target:item.target,base:item.version,dependencies:item.original.map{[$0.id]} ?? [],
                held:item.problem != nil,issue:item.problem))
        }
        for item in school.pending {
            values.append(DeliveryEntry(id:item.id,owner:owner,kind:item.label,device:item.device,space:item.call.space,
                target:item.target,base:item.version,held:item.problem != nil,issue:item.problem))
        }
        for item in spare.pending {
            values.append(DeliveryEntry(id:item.id,owner:owner,kind:"Answer",device:item.device,space:item.space,target:item.item,
                dependencies:clips.filter{$0.id==item.clip}.compactMap{$0.call.operation},held:item.problem != nil,issue:item.problem))
        }
        for alert in alertJournal.queue {
            let refs=alert.call.command.items ?? []
            values.append(DeliveryEntry(id:alert.id,owner:owner,kind:"Notification",device:alert.device,
                target:alert.call.command.id,base:alert.call.command.base,
                dependencies:agenda.queue.filter{a in refs.contains{$0.id==a.projected.id}}.map(\.id),
                held:alert.problem != nil,issue:alert.problem))
        }
        for item in withdrawals ?? [] where item.owner==account.owner {
            values.append(DeliveryEntry(id:item.operation,owner:owner,kind:"Withdraw",device:item.device,
                space:item.space,target:item.decision,base:item.version))
        }
        return values.map{current in
            guard var previous=ledger.entries[current.id],previous.confirmed==nil else {return current}
            previous.device=current.device
            previous.space=current.space ?? previous.space
            if current.held,let issue=current.issue {previous.issue=issue;previous.held=true}
            if current.kind=="Capture",let issue=clips.first(where:{$0.id==current.target})?.problem {previous.issue=issue;previous.held=true}
            previous.dependencies=current.dependencies
            return previous
        }
    }
    func canDeliver(_ id:String,manual:Bool,now:Date=Date())->Bool {
        guard let entry=ledger.entries[id] else {return true}
        if manual && entry.retryAllowed==true {return entry.confirmed==nil}
        return entry.automatic(now)
    }
    mutating func acceptQueued(_ id:String,_ reply:Reply,
                               apply:(inout Notebook,Reply)throws->Void)throws {
        guard let entry=ledger.entries[id],entry.owner==owner,entry.device==account?.device,
              let receipt=reply.receipt,receipt.operation==id else {throw CarryIssue.unconfirmed}
        var after=self
        try apply(&after,reply)
        try after.ledger.accept(entry,receipt)
        self=after
    }
    mutating func rememberDependencies() {
        let waiting=activeChanges
        let current=Set(waiting.map(\.id))
        for entry in waiting {
            var value=entry
            if let previous=ledger.entries[entry.id] {
                value.dependencies=previous.dependencies+entry.dependencies.filter{!previous.dependencies.contains($0)}
            }
            ledger.entries[entry.id]=value
        }
        ledger.entries=ledger.entries.filter{$0.value.confirmed != nil || current.contains($0.key)}
    }
    func queuedSaves(for owner:String,now:Date=Date())throws->[Write] {
        try pendingSaves(for:owner).filter{ledger.entries[$0.operation]?.automatic(now) != false}
    }
}

struct UploadStatus:Decodable {
    let transfer,device,clip,prefix:String
    let offset:Int
    let expires:Int64
}

struct UploadCall:Encodable {
    struct Description:Encodable {
        struct File:Encodable {
            let name,sha256:String
            let bytes:Int
            let charset:String?
        }
        let title:String
        let capturedAt:Int64
        let text:String
        let space,task:String?
        let origin:String
        let file:File
    }
    struct Command:Encodable {
        let kind:String
        var metadata:Description?
        var offset:Int?
        var hash:String?
        var data:Data?
    }
    let action="uploadClip"
    let owner,device,transfer,clip:String
    var command:Command
    init(_ item:QueuedClip,account:Account,original:CaptureBody.Original)throws {
        guard item.device==account.device,item.valid(for:account.owner),
              let id=item.call.operation,let c=item.call.command,let date=c.capturedAt,
              let title=c.title,let origin=c.origin,let body=c.body else {throw CarryIssue.wrongAccount}
        let digest=original.data.sha256
        if let saved=original.sha256,saved != digest {throw CarryIssue.storage}
        owner=account.owner;device=account.device;transfer=id;clip=item.id
        let metadata=Description(title:title,capturedAt:date,text:body.text,space:c.space,task:c.task,origin:origin,
            file:.init(name:original.name,sha256:digest,bytes:original.bytes,charset:original.charset))
        command=Command(kind:"begin",metadata:metadata)
    }
    func validated(_ reply:Reply,original:CaptureBody.Original,after:Int=0)throws->UploadStatus {
        guard after>=0,after<=original.bytes,original.bytes==original.data.count,
              let status=reply.upload,status.transfer==transfer,status.clip==clip,status.device==device,
              (after...original.bytes).contains(status.offset),
              (status.offset==original.bytes || status.offset%PackBudget.chunk==0),
              status.prefix==Data(original.data.prefix(status.offset)).sha256 else {throw CarryIssue.unconfirmed}
        return status
    }
}
