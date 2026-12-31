import Foundation

struct PreparationCall:WorkspaceCall {
    let action="prepareSession"
    let owner:String?
    var operation:String?=newID()
    let command:SectionBlock
}
struct PreparationPolicy:Codable {
    let enabled:Bool
    let version:Int
    var mode:String?
    var until:Int64?
    var ceilingCents:Int?
    let jobs:[Preparation]
    var taskCreation,taskRevision,taskLink,deadlineChoice,deadlineRevision:Bool?
    var available:Bool {enabled && mode != nil}
    var label:String {mode=="workspace" ? "Workspace Sprite":mode=="private" ? "Private Sprite":"Simulation"}
    var permission:SectionBlock {["kind":.string("permission"),"version":.int(version),"enabled":.bool(!enabled)]}
    var pending:[Preparation] {jobs.filter{$0.state=="review"}}

    // Zero means "run now" on the service. A time left in an open form
    // must never silently turn a later request into an immediate one.
    enum Timing:Equatable {
        case ready(Int64), passed, outsideWindow, unavailable
        var canSend:Bool {
            if case .ready=self {return true}
            return false
        }
    }
    func timing(for date:Date?,now:Date)->Timing {
        guard available,let until,now.alertMS<until else {return .unavailable}
        guard let date else {return .ready(0)}
        guard date.alertMS>now.alertMS else {return .passed}
        guard date.alertMS<until,date.timeIntervalSince(now)<=30*86400 else {return .outsideWindow}
        return .ready(date.alertMS)
    }
}
struct Preparation:Codable,Identifiable {
    struct Meter:Codable {
        var start:Double?
        let end:Double
        let observedAt:Int64
        let later:Bool
    }
    struct Attempt:Codable,Identifiable {
        var meter:Meter?
        let id,state:String
        let started:Int64
        var ended,contact,checkpointAt:Int64?
        let reads,ceilingCents,inputBytes,outputBytes,storageBytes,renewals:Int
        var cpuMs,elapsedMs:Int?
        var resumed:Bool?
        var message:String?
    }
    struct Plan:Codable {
        struct Step:Codable {let instruction:String;let minutes:Int}
        let steps:[Step]
        let source:SourceSpot
        let reason,quote:String
        var caution,deadline:String?
    }
    let id,space,file,revision,provider,mode,outcome,zone,state,progress,requestedBy:String
    let scheduledAt,runAt,expires:Int64
    var completedAt,next:Int64?
    let minutes,version,ceilingCents:Int
    let attempts:[Attempt]
    var plan:Plan?
    var retryable:Bool?
    var choice,task:String?
    var linkedSource:SourceSpot?
    var previousRevision:String?
    var followRevision:Bool?
    var workerLabel:String {mode=="workspace" ? "Workspace Sprite":mode=="private" ? "Private Sprite":"Simulation"}
    // Only the service's completed attempt can substantiate a Box check.
    // Neither a scheduled time nor a cached plan is a connector receipt.
    var checkedBoxAt:Int64? {
        guard mode=="workspace",provider=="box",state=="review" || state=="finished",
              let completedAt,let plan,plan.source.file==file,plan.source.revision==revision,
              let attempt=attempts.last,attempt.state=="committed",attempt.reads>0,
              let checkpoint=attempt.checkpointAt,attempt.ended==completedAt,
              attempt.started<=checkpoint,checkpoint<=completedAt else {return nil}
        return completedAt
    }
    var label:String {
        switch state {
        case "waiting":return "Scheduled"
        case "running":return "Preparing"
        case "review":return "Ready for review"
        case "blocked":return "On hold"
        case "failed":return "Couldn’t prepare"
        case "cancelled":return "Cancelled"
        default:return "Finished"
        }
    }
    func command(_ kind:String,choice:String?=nil,policy:Int?=nil)->SectionBlock {
        var result:SectionBlock=["job":.string(id),"kind":.string(kind),"version":.int(version)]
        if let choice {result["choice"] = .string(choice)}
        if let policy {result["policy"] = .int(policy)}
        return result
    }
}
extension FileInfo {
    var readableBrief:Bool {["text","markdown","pdf","csv"].contains(kind)}
}
extension Desk {
    var schedule:PreparationPolicy? {account?.library?.schedule}
    var reviewCount:Int {
        let edits=account?.reviews.count ?? 0
        let plans=schedule?.pending.count ?? 0
        return edits+plans+decisions.filter(\.pending).count
    }
    func sessions(job:String?=nil,file:String?=nil) {
        sessionJob=job;sessionBrief=file;panel = .sessions
    }
    func changePreparation(_ command:SectionBlock) {
        guard let owner=account?.owner else {return}
        Task {
            let receipt=await projectCall(PreparationCall(owner:owner,command:command))
            // A review can discover a changed file and withdraw the plan.
            // Pick up the new job state without losing the service explanation.
            if receipt==nil,let kind=command["kind"]?.string,["review","makeTask","linkTask","reviseDeadline"].contains(kind),
               session?.owner==owner,!locked,!offline {
                await refresh(quiet:true)
            }
        }
    }
}

// A changed brief creates a new request. Keep the old attempt and its
// receipt intact. Editing the goal never schedules anything by itself.
struct SessionRenewal:Equatable {
    let target:EvidenceFile
    let job,previous,goal:String
    let version,minutes,policy:Int
    init?(_ id:String,account:Account,now:Date=Date()) {
        guard let access=account.library?.schedule,access.available,
              let until=access.until,until>now.alertMS,
              let prior=access.jobs.first(where:{$0.id==id}),prior.state=="blocked",prior.retryable != true,
              let meta=account.library?.files?.first(where:{$0.space==prior.space && $0.file==prior.file}),
              meta.revision != prior.revision,meta.provider==prior.provider,
              let source=EvidenceFile(meta,space:prior.space,in:account) else {return nil}
        target=source;job=id;previous=prior.revision;goal=prior.outcome
        version=prior.version;minutes=prior.minutes;policy=access.version
    }
}
