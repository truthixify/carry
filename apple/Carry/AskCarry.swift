import Foundation

enum AskIntent:Equatable {
    case gap,date(Int),tomorrow,resume(String),applications,tool,find(String),prepare,edit,unknown
    static let examples=[
        "What should I do before my meeting?",
        "Remind me about the thought I had last Wednesday.",
        "Move unfinished work to tomorrow.",
        "Let’s continue my research proposal.",
        "Track the applications I’ve submitted."
    ]
    static let revision="carry-3"
    static let weekdays=["monday","tuesday","wednesday","thursday","friday","saturday","sunday"]
    static func words(_ text:String)->[String] {
        text.lowercased().split{!$0.isLetter && !$0.isNumber}.map(String.init)
    }
    init(_ request:String) {
        let tokens=Self.words(request),terms=Set(tokens)
        func has(_ choices:String...)->Bool {!terms.isDisjoint(with:choices)}
        let ordered=tokens.joined(separator:" ")
        let raw=request.trimmingCharacters(in:.whitespacesAndNewlines)
        if let example=Self.translatedExample(raw) {self=example;return}
        let unsafe=tokens.isEmpty || has("except","without","never","cancel","delete","send","publish","don","not","instead","unless")
        if let word=tokens.first,["find","locate","search","chercher","trouver","ابحث"].contains(word) {
            guard raw.lowercased().hasPrefix(word) else {self = .unknown;return}
            var tail=String(raw.dropFirst(word.count)).trimmingCharacters(in:.whitespacesAndNewlines)
            let strip=word=="ابحث" ? "عن ":["find","locate","search"].contains(word) ? "for ":""
            if !strip.isEmpty,tail.lowercased().hasPrefix(strip) {
                tail=String(tail.dropFirst(strip.count)).trimmingCharacters(in:.whitespacesAndNewlines)
            }
            if let left=tail.first,["\"","“","«"].contains(left) {
                let right:Character=left=="“" ? "”":left=="«" ? "»":"\""
                let body=String(tail.dropFirst().dropLast()).trimmingCharacters(in:.whitespacesAndNewlines)
                if tail.last==right,!body.contains(right),(1...240).contains(body.utf16.count) {
                    self = .find(body)
                } else {self = .unknown}
                return
            }
            // A lookup cannot become a plan, an edit or a tool proposal.
            self = !unsafe && (1...240).contains(tail.utf16.count) ? .find(tail):.unknown
            return
        }
        if unsafe {
            self = .unknown;return
        }
        var matches:[AskIntent]=[]
        if has("before","until","gap") && has("meeting","appointment","class","lecture","commitment") {matches.append(.gap)}
        for (i,day) in Self.weekdays.enumerated() where ordered.contains("last "+day) || ordered.contains("previous "+day) {
            matches.append(.date(i+1))
        }
        if has("tomorrow") && has("move","shift","postpone","reschedule","plan") &&
            has("work","tasks","unfinished","remaining","incomplete","leftovers") {matches.append(.tomorrow)}
        if let i=tokens.firstIndex(where:{["continue","resume","reopen"].contains($0)}) {
            let tail=tokens.dropFirst(i+1).filter{!["on","my","the","that","this","please","with","our"].contains($0)}
            matches.append(.resume(tail.joined(separator:" ")))
        }
        if has("applications","application") && has("track","tracker","organize","table","list") {matches.append(.applications)}
        if matches.isEmpty,ToolFamily.suggest(request) != nil,
           has("create","build","turn","register","make","track","tracker","paired","receipt","tutoring","board","log","counter") {
            matches.append(.tool)
        }
        if has("offline","pack") && has("prepare","save","pack","ready","available") {matches.append(.prepare)}
        if has("edit","suggest","propose") && has("note","paragraph","change","edit","revision") {matches.append(.edit)}
        self=matches.count==1 ? matches[0]:.unknown
    }
}

struct AskScope:Equatable {
    let owner:String
    let spaces:Set<String>
    var note:String?
    var block:String?
    var revision:Int?
    var selected:LectureValue.Passage?
    let policy:Int
    static func permitted(_ b:Notebook)->[Space] {
        (b.account?.spaces ?? []).filter{b.memory?.excluded.contains($0.id) != true && !b.dayPreferences.excluded.contains($0.id)}
    }
    init(_ b:Notebook,spaces:Set<String>,note:String?=nil,block:String?=nil) {
        owner=b.owner;self.spaces=spaces;policy=b.memory?.version ?? 0
        self.note=note;self.block=block;revision=b.note(note)?.revision
    }
    func valid(_ b:Notebook,at now:Date)->Bool {
        guard owner==b.account?.owner,!spaces.isEmpty,spaces.isSubset(of:Set(Self.permitted(b).map(\.id))),
              policy==(b.memory?.version ?? 0),(b.account?.offlineUntil ?? 0)>now.alertMS else {return false}
        if let note {
            guard let n=b.note(note),n.revision==revision,spaces.contains(n.space),
                  block==nil || n.textBlock(block) != nil else {return false}
            if let selected {
                guard selected.block==block,b.draft(note)==nil,
                      LectureValue(revision:n.revision,passage:selected).selected(n) != nil else {return false}
            }
        }
        return true
    }
    func includes(_ n:Note)->Bool {spaces.contains(n.space) && (note==nil || n.id==note)}
    func notes(_ b:Notebook,at now:Date)->[Note] {
        valid(b,at:now) ? (b.account?.notes ?? []).filter(includes):[]
    }
}
struct AskTurn:Identifiable {
    let id=newID()
    let request:String
    let input:String
    let at:Date
    let scope:AskScope
    let zone:TimeZone
    var intent:AskIntent {AskIntent(request)}
    var outcome:String?
}
struct Conversation {
    var scope:AskScope
    var text=""
    var input="Typed"
    var turns:[AskTurn]=[]
    var visible:String?
    var expires:Date
    var paused=false
    init(scope:AskScope,now:Date=Date()){
        self.scope=scope;expires=now.addingTimeInterval(900)
    }
    func usable(_ b:Notebook,at now:Date=Date())->Bool {now<expires && scope.valid(b,at:now)}
    mutating func ask(in b:Notebook,now:Date=Date())throws {
        let trimmed=text.trimmingCharacters(in:.whitespacesAndNewlines)
        guard !paused,!trimmed.isEmpty,trimmed.utf16.count<=1000,usable(b,at:now) else {throw CarryIssue.unconfirmed}
        let turn=AskTurn(request:trimmed,input:input,at:now,scope:scope,zone:AgendaSelection(b).zone)
        turns=Array((turns+[turn]).suffix(12));visible=turn.id
        text="";input="Typed";expires=now.addingTimeInterval(900)
    }
    mutating func insert(_ words:SpokenWords)->String {
        let heard=words.text.trimmingCharacters(in:.whitespacesAndNewlines)
        guard !paused,!heard.isEmpty,!words.parts.isEmpty else {return "No clear words. You can keep typing."}
        text=text.isEmpty ? heard:text+" "+heard
        input="On-device speech"
        visible=nil
        if words.parts.contains(where:{!$0.confidence.isFinite || $0.confidence<0.65}) {
            return "Some words may be wrong. Check names, dates and numbers before asking."
        }
        return "Review the transcript. You can correct it before asking."
    }
    mutating func correct(_ turn:AskTurn) {
        guard turns.contains(where:{$0.id==turn.id}),turn.scope==scope else {return}
        text=turn.request;input="Corrected text";paused=false;visible=nil
    }
}
struct AskMatch:Identifiable {
    let note:Note
    let space:String
    let date:Date
    let block:String?
    let revision:Int
    let reason:String
    let place:SavedPlace?
    var start:Int?
    var end:Int?
    var id:String {note.id+"-"+String(revision)+"-"+(place?.id ?? block ?? "note")+"-"+String(start ?? 0)}
    var excerpt:String? {
        guard revision==note.revision,let paragraph=note.textBlock(block)?.text else {return nil}
        if let start,let end,start>=0,end>start,end<=paragraph.utf16.count,
           let range=Range(NSRange(location:start,length:end-start),in:paragraph) {return String(paragraph[range])}
        return String(paragraph.prefix(280))
    }
}
struct AskLookup {
    let matches:[AskMatch]
    let day:String?
    private(set) var more=false
    var clarify:Bool {matches.count>1}
    static func prior(_ weekday:Int,now:Date,zone:TimeZone)->Date? {
        guard (1...7).contains(weekday) else {return nil}
        let cal=Calendar.agenda(zone)
        let distance=(cal.isoWeekday(now)-weekday+7)%7
        return cal.date(byAdding:.day,value:distance==0 ? -7:-distance,to:cal.startOfDay(for:now))
    }
    init(_ turn:AskTurn,book b:Notebook,now:Date=Date()) {
        let cal=Calendar.agenda(turn.zone),intent=turn.intent,scope=turn.scope
        let date:Date?
        if case let .date(d)=intent {date=Self.prior(d,now:turn.at,zone:turn.zone)} else {date=nil}
        day=date.map{cal.dayKey($0)}
        func eligible(_ at:Date)->Bool {date.map{cal.isDate($0,inSameDayAs:at)} ?? true}
        var found:[AskMatch]=[]
        let saved=b.account?.library?.checkpoints ?? []
        let activity=b.account?.library?.activity ?? []
        for n in scope.notes(b,at:now) {
            guard let space=b.account?.spaces.first(where:{$0.id==n.space}) else {continue}
            let title=space.display(in:b.account?.spaces ?? [])
            let places=saved.filter{$0.state=="ready" && $0.space==n.space && $0.position?.note==n.id}.sorted{$0.at>$1.at}
            let preferred=scope.block ?? n.textBlock()?.id
            if case let .find(text)=intent {
                for paragraph in n.blocks where paragraph.kind=="text" && (scope.block==nil || scope.block==paragraph.key) {
                    let body=paragraph.bodyText
                    var cursor=body.startIndex
                    while cursor<body.endIndex,let range=body.range(of:text,options:[.caseInsensitive,.diacriticInsensitive],
                            range:cursor..<body.endIndex),!range.isEmpty {
                        cursor=range.upperBound
                        let selection=NSRange(range,in:body)
                        guard (body as NSString).rangeOfComposedCharacterSequences(for:selection)==selection else {continue}
                        if found.count>=50 {more=true;break}
                        found.append(.init(note:n,space:title,date:n.updatedAt.asDate,block:paragraph.key,revision:n.revision,
                            reason:"Exact words in the saved note",place:nil,start:selection.location,end:NSMaxRange(selection)))
                    }
                    if more {break}
                }
                if more {break}
                continue
            }
            if case let .resume(subject)=intent {
                let words=Set(AskIntent.words(subject))
                let names=Set(AskIntent.words(n.title+" "+space.title+" "+(places.first?.title ?? "")))
                if !words.isEmpty,!words.isSubset(of:names) {continue}
                if let focus=scope.checkedPassage(in:b,at:now) {
                    found.append(.init(note:n,space:title,date:n.updatedAt.asDate,block:focus.block,revision:n.revision,
                        reason:"Selected in this conversation",place:nil,start:focus.start,end:focus.end))
                    continue
                }
            } else if date==nil {continue}
            if let place=places.first(where:{eligible($0.at.asDate) && (scope.block==nil || $0.position?.block==scope.block)}),let p=place.position {
                found.append(.init(note:n,space:title,date:place.at.asDate,block:p.block,revision:p.revision,
                    reason:"Saved place · "+place.device,place:place,start:p.start,end:p.end))
                continue
            }
            if eligible(n.updatedAt.asDate) {
                found.append(.init(note:n,space:title,date:n.updatedAt.asDate,block:preferred,revision:n.revision,reason:"Saved note · "+n.updatedBy,place:nil))
            } else if let e=activity.filter({$0.note==n.id && $0.space==n.space && $0.revision != nil && eligible($0.at.asDate)}).max(by:{$0.at<$1.at}),
                      let r=e.revision {
                found.append(.init(note:n,space:title,date:e.at.asDate,block:nil,revision:r,reason:"Earlier revision · "+e.by,place:nil))
            }
        }
        matches=found.sorted{a,b in
            if (a.place != nil) != (b.place != nil) {return a.place != nil}
            if a.date != b.date {return a.date>b.date}
            if a.note.id==b.note.id && a.block==b.block {return (a.start ?? 0)<(b.start ?? 0)}
            return a.id<b.id
        }
    }
}
