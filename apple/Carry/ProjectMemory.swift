import Foundation

struct MemoryPreference:Codable,Equatable {
    let space:String
    let minutes:Int
    let at:Int64
}
struct MemoryCatalog:Codable,Equatable {
    let version:Int
    let stamp:String
    let paused:Bool
    let excluded:[String]
    let preferences:[MemoryPreference]
    let connected:Bool
    var remainingCharacters,remainingRequests:Int?
    let removing:Int
    var answerCitation:Bool?
    var storesText:Bool?
    func preference(_ space:String)->MemoryPreference? {
        guard !excluded.contains(space) else {return nil}
        return preferences.first{$0.space==space && (5...180).contains($0.minutes)}
    }
}
struct MemoryFact:Decodable,Identifiable {
    let id,space,kind,state,index:String
    let at,expires:Int64
    var lastUse,indexedAt,checkedAt:Int64?
    var title:String?
    var size:Int?
    var mayStoreText:Bool?
    var status:String {
        switch index {
        case "sending":return "Write in progress"
        case "sent":return "Sent · visibility unconfirmed"
        case "visible":return "Visible in related search"
        case "removing":return "Excluded · removal pending"
        default:return "Exact lookup only"
        }
    }
}
struct MemoryResult:Decodable,Identifiable {
    let hit:SearchHit
    let link:SectionBlock
    let proof,reason:String
    let fact:String?
    let score:Double?
    var id:String {proof}
}
struct MemoryPage:Decodable {
    let owner,device:String
    let catalog:MemoryCatalog
    let facts:[MemoryFact]
    let results:[MemoryResult]?
    let clarify,notice,operation:String?
    let checked:Int64
    var workspaceCursor:String?
    func valid(in book:Notebook,at now:Date=Date())->Bool {
        guard owner==book.account?.owner,device==book.account?.device,
              workspaceCursor==nil || workspaceCursor==book.account?.cursor,
              (book.account?.library?.memory?.version ?? 0)<=catalog.version,
              !facts.contains(where:{$0.expires.asDate<=now}) else {return false}
        let items=results ?? []
        guard Set(items.map(\.proof)).count==items.count else {return false}
        return items.allSatisfy {v in
            guard !catalog.excluded.contains(v.hit.space),v.resolves(in:book) else {return false}
            if let id=v.fact,!facts.contains(where:{$0.id==id && $0.space==v.hit.space && $0.state=="current"}) {return false}
            return true
        }
    }
}
struct MemoryCall:Encodable {
    let action="memory"
    let owner:String
    var command:SectionBlock
    init(owner:String,version:Int,kind:String,fields:SectionBlock=[:],operation:String=newID()) {
        self.owner=owner
        command=fields
        command["kind"] = .string(kind)
        if !["list","inspect","exact"].contains(kind) {
            command["version"] = .int(version)
            command["operation"] = .string(operation)
        }
    }
}
struct SessionContext:Equatable {
    let owner,space,task:String
    let expires:Date
    init?(owner:String,space:String,task:String,minutes:Int,now:Date=Date()) {
        let text=task.trimmingCharacters(in:.whitespacesAndNewlines)
        guard !owner.isEmpty,!space.isEmpty,!text.isEmpty,text.utf16.count<=240,(1...60).contains(minutes) else {return nil}
        self.owner=owner;self.space=space;self.task=text;expires=now.addingTimeInterval(Double(minutes*60))
    }
    func active(_ owner:String,_ space:String,at now:Date)->Bool {self.owner==owner && self.space==space && now<expires}
}
struct StudyLength:Equatable {
    let preference:MemoryPreference?
    let observation:StudyDuration?
    var minutes:Int? {preference?.minutes ?? observation?.minutes}
}
extension Notebook {
    var memory:MemoryCatalog? {account?.library?.memory}
    func learns(_ space:String)->Bool {
        let prefs=dayPreferences
        return prefs.learn && !prefs.excluded.contains(space) && memory?.paused != true && memory?.excluded.contains(space) != true
    }
    func lengthForStudy(_ item:AgendaOccurrence)->StudyLength {
        let space=item.space
        guard !item.value.private,!item.value.fixed,dayPreferences.includes(item) else {return StudyLength(preference:nil,observation:nil)}
        if item.value.kind == .session,let preference=memory?.preference(space) {return StudyLength(preference:preference,observation:nil)}
        let used=learns(space) ? agenda.observations?.last(where:{
            $0.entry==item.entry && $0.space==space && (1...1440).contains($0.minutes)
        }):nil
        return StudyLength(preference:nil,observation:used)
    }
    mutating func clearObservations(_ space:String) {
        agenda.observations?.removeAll{$0.space==space}
    }
    mutating func applyMemoryPrivacy() {
        guard let memory,let prior=agenda.observations,!prior.isEmpty else {return}
        if memory.paused {agenda.observations=nil}
        else {agenda.observations=prior.filter{!memory.excluded.contains($0.space)}}
    }
}


// A jump from a spoken answer or a prepared plan can only search its own
// project. The anchor carries no transcript, token or saved search text.
struct ProjectMemoryAnchor:Equatable {
    enum Origin:Equatable {
        case answer(String,String)
        case session(String,Int)
    }
    let owner,device,space:String
    let origin:Origin
    init?(answer:VoiceDraft,in book:Notebook) {
        guard let a=book.account,answer.item.owner==a.owner,answer.canEdit,!answer.words.isEmpty else {return nil}
        owner=a.owner;device=a.device;space=answer.item.space
        origin = .answer(answer.id,VoiceDraft.digest(Data(answer.words.utf8)))
        guard words(in:book) != nil else {return nil}
    }
    init?(job:Preparation,in book:Notebook) {
        guard let a=book.account else {return nil}
        owner=a.owner;device=a.device;space=job.space
        origin = .session(job.id,job.version)
        guard words(in:book) != nil else {return nil}
    }
    func words(in book:Notebook)->String? {
        guard let a=book.account,a.owner==owner,a.device==device,
              a.spaces.contains(where:{$0.id==space}),book.memory?.excluded.contains(space) != true else {return nil}
        switch origin {
        case .answer(let id,let digest):
            guard let v=book.voice(id),v.canEdit,v.item.space==space,v.problem(book)==nil,
                  VoiceDraft.digest(Data(v.words.utf8))==digest else {return nil}
            return v.words
        case .session(let id,let version):
            guard let job=a.library?.schedule?.jobs.first(where:{$0.id==id && $0.space==space && $0.version==version}),
                  job.state=="review" || (job.state=="finished" && job.choice=="keep"),
                  let location=job.plan?.source,location.file==job.file,location.revision==job.revision,
                  let meta=a.library?.files?.first(where:{$0.file==job.file && $0.revision==job.revision}),
                  EvidenceFile(meta,space:space,in:a) != nil else {return nil}
            return job.outcome
        }
    }
    func suggestion(in book:Notebook)->String? {
        guard let words=words(in:book) else {return nil}
        var text=""
        for character in words {
            guard text.utf16.count+character.utf16.count<=240 else {break}
            text.append(character)
        }
        return text
    }
}
