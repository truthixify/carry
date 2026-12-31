import Foundation
import PencilKit

struct PackOptions:Codable,Equatable {
    var goal=""
    var minutes=25
    var allowance=10_000_000
    var departure=Date().addingTimeInterval(3600)
    var wifiOnly=true
    var include:Set<String>=[]
    var extra:Set<String>=[]
    var exercise:String?
    var practice:String?
    var lecture:String?
    var task:String?
    var valid:Bool {
        (1...360).contains(minutes) && (1...1_000_000_000).contains(allowance) &&
        !goal.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty && goal.utf16.count<=240
    }
}

struct PackEntry:Codable,Equatable,Identifiable {
    var meta:FileInfo
    var reason:String
    var required:Bool
    var id:String {meta.id}
    var key:String {Data([meta.space,meta.file,meta.revision,meta.digest].joined(separator:"/").utf8).sha256}
    var viewer:String {
        switch meta.kind {
        case "pdf":return "PDF and Pencil"
        case "photo":return "Image"
        case "audio":return "Audio player"
        case "csv":return "Original table text"
        default:return "Text"
        }
    }
    func accessible(in book:Notebook,now:Date,exact:Bool=true)->Bool {
        guard let account=book.account,(account.offlineUntil ?? 0)>now.alertMS,
              account.spaces.contains(where:{$0.id==meta.space}),
              let active=account.library?.files?.first(where:{$0.file==meta.file && $0.space==meta.space && $0.provider==meta.provider}),
              !exact || (active.digest==meta.digest && active.revision==meta.revision && active.bytes==meta.bytes)
        else {return false}
        if active.provider=="local" {return true}
        return account.library?.box?.contains{$0.file==meta.file && $0.space==meta.space &&
            ["active","renamed","moved"].contains($0.status ?? "")}==true
    }
}

enum PackPhase:String,Codable {
    case preparing,paused,incomplete,ready,outdated,removed
    var title:String {
        switch self {
        case .preparing:return "Preparing"
        case .paused:return "Paused"
        case .incomplete:return "Needs attention"
        case .ready:return "Ready offline"
        case .outdated:return "Needs a fresh check"
        case .removed:return "Removed"
        }
    }
}

struct PackStatus:Codable {
    let device,space,note,pack:String
    let revision,sequence:Int
    let state:PackPhase
    let at:Int64
}

struct PackReport:Encodable {
    let action="reportPack"
    let owner,device,space,note,pack:String
    let revision,sequence:Int
    let state:PackPhase
}

struct PackReceipt:Codable,Equatable {
    var offset=0
    var hash=""
    var opened:Date?
    var attempts=0
    var checked:Date?
    var issue:PackIssue?
}

struct StudyPack:Codable,Identifiable {
    let format:Int
    let id,owner,space,note:String
    let revision:Int
    var device:String
    var options:PackOptions
    var entries:[PackEntry]
    let exercise:ShortItem?
    var practiceVersion:Int?
    var lectureVersion:Int?
    var state:PackPhase = .preparing
    var sequence=0
    var reported:Int?
    var created=Date()
    var checked:Date?
    var statusTime:Date?
    var problem:String?
    var progress:[String:PackReceipt]=[:]
    var spent=0
    var reserved=0
    var uncertain=0
    var downloaded=0
    var remaining:Int {max(0,options.allowance-spent-reserved-uncertain)}
    var report:PackReport {
        PackReport(owner:owner,device:device,space:space,note:note,pack:id,revision:revision,sequence:sequence,state:state)
    }
    mutating func update(_ phase:PackPhase,_ issue:String?=nil,now:Date=Date()) {
        if reserved>0 {uncertain+=reserved;reserved=0}
        if state != phase || problem != issue || statusTime==nil {statusTime=now}
        state=phase;problem=issue;checked=now;sequence+=1
    }
    func belongs(to account:Account?)->Bool {
        guard owner==account?.owner,format==1,UUID(uuidString:id) != nil,revision>0,options.valid,
              exercise==nil || (exercise?.owner==owner && exercise?.note==note && exercise?.space==space && exercise?.valid==true),
              entries.count<=500,Set(entries.map(\.key)).count==entries.count,
              entries.allSatisfy({$0.meta.space==space && (0...PickedSource.limit).contains($0.meta.bytes)}) else {return false}
        return [spent,reserved,uncertain,downloaded].allSatisfy{(0...2_000_000_000).contains($0)}
    }
    func hasAccess(_ book:Notebook,at now:Date=Date())->Bool {
        guard let account=book.account,account.owner==owner,account.device==device,book.note(note)?.space==space,
              (account.offlineUntil ?? 0)>now.alertMS,account.spaces.contains(where:{$0.id==space}) else {return false}
        return true
    }
    func current(_ book:Notebook,at now:Date=Date())->Bool {
        guard hasAccess(book,at:now),book.note(note)?.revision==revision,
              entries.allSatisfy({$0.accessible(in:book,now:now)}) else {return false}
        if let id=options.practice {
            guard let c=book.card(id),c.note==note,c.space==space,c.version==practiceVersion,c.eligible(in:book,now:now) else {return false}
        }
        if let id=options.lecture {
            guard let m=book.marker(id),m.note==note,m.space==space,m.version==lectureVersion,m.current(in:book) else {return false}
        }
        if let exercise,!book.spare.items.contains(exercise) {return false}
        // A draft, source link or project task can acquire another
        // required file without changing the saved note revision.
        guard let ownerNote=book.note(note) else {return false}
        let requested=PackProposal(ownerNote,options:options,book:book,now:now)
        return requested.matches(self)
    }
    func localCheck(_ book:Notebook)throws {
        guard current(book),let copy=book.note(note),copy.textBlock() != nil || copy.pages?.isEmpty==false else {throw PackIssue.stale}
        for sheet in (copy.pages ?? [])+(book.draft(note)?.write.pages ?? []) where !sheet.removed {
            guard (try? PKDrawing(data:sheet.drawing)) != nil else {throw PackIssue.local}
        }
        if let c=book.card(options.practice) {try c.checkMaterial(book,now:Date())}
        if let exercise,exercise.revision != copy.revision || !exercise.valid {throw PackIssue.stale}
    }
}

struct PackProposal {
    let note:Note
    let options:PackOptions
    let exercise:ShortItem?
    var card:PracticeCard?
    var marker:LectureMarker?
    var items=[PackEntry]()
    var missing=[String]()
    var bytesHere=0
    var bytesNeeded=0
    var temporary=0
    var estimate=PackBudget.overhead
    var delta:Int {options.allowance-estimate}
    var fits:Bool {options.valid && delta>=0 && missing.isEmpty}
    var freeNeeded:Int {bytesNeeded+temporary+524288}

    init(_ note:Note,options:PackOptions,book:Notebook,available:[String:Int]=[:],now:Date=Date()) {
        self.options=options;self.note=note
        let account=book.account
        let files=(account?.library?.files ?? []).filter{$0.space==note.space}
        exercise=book.spare.items.first{$0.id==options.exercise && $0.note==note.id && $0.revision==note.revision &&
            $0.format.practice && $0.valid && $0.visible(in:book)}
        if (account?.offlineUntil ?? 0)<=now.alertMS {missing.append("Reconnect to renew offline access.")}
        if options.exercise != nil && (exercise==nil || (exercise?.seconds ?? 0)>options.minutes*60) {
            missing.append("Choose a prepared exercise that fits this session.")
        }
        var needed=[String:String](),unavailable=Set<String>()
        func use(_ id:String,_ revision:String?,_ reason:String,digest:String?=nil) {
            guard let meta=files.first(where:{$0.file==id}),revision==nil || meta.revision==revision,
                  digest==nil || digest==meta.digest else {
                let title=files.first(where:{$0.file==id})?.name ?? "A linked source"
                unavailable.insert(title+" needs its original revision. Review the source before preparing.")
                return
            }
            needed[id]=reason
        }
        func link(_ m:LectureMarker) {
            if let a=m.value.audio {use(a.file,a.revision,"Lecture audio")}
            if let s=m.value.slide {use(s.file,s.revision,"Lecture slide")}
        }
        for file in options.include {use(file,nil,"Chosen reading")}
        for file in options.extra where !files.contains(where:{$0.file==file}) {
            unavailable.insert(String(localized:"An extra is no longer available. Remove extras or choose it again."))
        }
        if let id=options.practice {
            if let c=book.card(id),c.note==note.id,c.space==note.space,book.waitingLesson(id)==nil,
               (try? c.checkMaterial(book,now:now)) != nil,c.minutes*60+(exercise?.seconds ?? 0)<=options.minutes*60 {
                card=c
                if let m=book.marker(c.marker) {link(m)}
            } else {missing.append("Choose a current practice question that fits this session.")}
        }
        if let id=options.lecture {
            if let m=book.marker(id),m.note==note.id,m.space==note.space,m.current(in:book),book.waitingLesson(id)==nil {
                marker=m;link(m)
            } else {missing.append("Review the current lecture marker before preparing.")}
        }
        if let task=options.task {
            if let target=account?.spaces.first(where:{$0.id==note.space})?.details.tasks.first(where:{$0.id==task && !$0.done && $0.note==note.id}) {
                if let source=target.source {use(source.file,source.revision,"Linked to the task")}
            } else {missing.append("Choose an open task linked to this note.")}
        }
        for block in note.blocks+(book.draft(note.id)?.write.blocks ?? []) {
            if let ref=block.sourceReference {use(ref.file,ref.revision,"Attached to the note",digest:ref.digest)}
            if let evidence=block["evidence"]?.object,let file=evidence["file"]?.string {
                use(file,evidence["revision"]?.string,"Cited in the note")
            }
        }
        for claim in account?.library?.claims ?? [] where claim.note==note.id && claim.space==note.space {
            if let file=claim.source["file"]?.string {use(file,claim.cited,"Supports a claim")}
        }
        for citation in book.study?.citations.values ?? [:].values where citation.note==note.id && citation.source.space==note.space {
            if citation.source.local==nil {use(citation.source.file,citation.source.revision,"Quoted PDF",digest:citation.source.digest)}
            else {missing.append("Import the quoted local PDF to this project to include it.")}
        }
        missing.append(contentsOf:unavailable.sorted())
        for meta in files.sorted(by:{$0.id<$1.id}) where needed[meta.file] != nil || options.extra.contains(meta.file) {
            let file=PackEntry(meta:meta,reason:needed[meta.file] ?? "Optional extra",required:needed[meta.file] != nil)
            items.append(file)
            if !file.accessible(in:book,now:now) {missing.append(meta.name+" needs renewed access.")}
            if meta.kind=="binary" || meta.bytes<=0 {missing.append(meta.name+" has no supported offline viewer.")}
            let present=min(meta.bytes,max(0,available[file.key] ?? 0))
            let remaining=meta.bytes-present
            bytesHere+=present;bytesNeeded+=remaining
            estimate+=PackBudget.cost(remaining)
            if remaining>0 {temporary=max(temporary,meta.bytes)}
        }
    }

    func matches(_ pack:StudyPack)->Bool {
        guard missing.isEmpty,pack.note==note.id,pack.space==note.space,
              pack.revision==note.revision,pack.entries.count==items.count,
              exercise==pack.exercise,card?.version==pack.practiceVersion,marker?.version==pack.lectureVersion else {return false}
        let saved=Dictionary(pack.entries.map{($0.key,$0)},uniquingKeysWith:{first,_ in first})
        return items.allSatisfy{item in
            guard let value=saved[item.key] else {return false}
            return item.required==value.required && item.meta.bytes==value.meta.bytes &&
                item.meta.kind==value.meta.kind && item.meta.provider==value.meta.provider
        }
    }
    func prepare(_ book:Notebook,now:Date=Date())throws->StudyPack {
        guard let account=book.account,account.notes.contains(where:{$0.id==note.id && $0.space==note.space && $0.revision==note.revision}),
              card==book.card(options.practice),marker==book.marker(options.lecture),
              fits,items.count<=500 else {throw PackIssue.stale}
        let pack=StudyPack(format:1,id:newID(),owner:account.owner,space:note.space,note:note.id,revision:note.revision,
                         device:account.device,options:options,entries:items,exercise:exercise,
                         practiceVersion:card?.version,lectureVersion:marker?.version,created:now)
        guard pack.current(book,at:now) else {throw PackIssue.stale}
        return pack
    }
}

enum PackBudget {
    static let chunk=192*1024
    static let overhead=4096
    static func cost(_ raw:Int)->Int {
        guard raw>0 else {return 0}
        return ((raw+2)/3)*4 + ((raw+chunk-1)/chunk)*overhead
    }
}

enum PackIssue:String,Codable,LocalizedError,Equatable {
    case local,stale,network,storage,wifi,budget,corrupt,missing,unsupported
    var errorDescription:String? {
        switch self {
        case .local:return "Reopen the saved note and check its pages."
        case .stale:return "Access or a revision changed. Reconnect and check the project."
        case .network:return "Connection interrupted. Retry to continue from the last checked part."
        case .storage:return "More free space is needed. Remove extras or clear a downloaded copy."
        case .wifi:return "Waiting for unmetered Wi-Fi. You can change the connection setting."
        case .budget:return "This would exceed the remaining allowance. Increase the limit or remove extras."
        case .corrupt:return "The saved bytes failed verification. Try downloading this reading again."
        case .missing:return "The local copy is missing. Download the missing reading again."
        case .unsupported:return "Couldn’t open this revision in its offline viewer."
        }
    }
}

extension Notebook {
    var offlinePacks:[StudyPack] {
        get {lastBar ?? []}
        set {lastBar=newValue}
    }
    func pack(_ id:String)->StudyPack? {offlinePacks.first{$0.id==id}}
    mutating func recordPack(_ pack:StudyPack)throws {
        guard pack.belongs(to:account) else {throw CarryIssue.wrongAccount}
        if let i=offlinePacks.firstIndex(where:{$0.id==pack.id}) {offlinePacks[i]=pack}
        else {offlinePacks.insert(pack,at:0)}
    }
}
