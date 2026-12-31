import Foundation

enum ShortFormat:String,Codable,CaseIterable {
    case explanation,headline,citation,exercise,card
    var label:String {
        switch self {
        case .explanation:return "Explanation"
        case .headline:return "Choose a title"
        case .citation:return "Check a citation"
        case .exercise:return "Short exercise"
        case .card:return "Flashcard"
        }
    }
    var finish:String {
        switch self {
        case .explanation:return "Answer in your own words. Review any paragraph change separately."
        case .headline:return "Choose a new title for review, or keep the current title."
        case .citation:return "Read the source and record whether it supports the claim."
        case .exercise,.card:return "Try first, then compare with the saved answer."
        }
    }
    var practice:Bool {self == .card || self == .exercise}
}
enum ShortInput:String,Codable,CaseIterable {
    case either,voice,type
    var label:String {self == .voice ? "Speak only":self == .type ? "Quiet · type":"Speak or type"}
}
struct ShortRequest:Codable,Equatable {
    var minutes=7
    var input:ShortInput = .either
    var selected:Set<String>=[]
    var offline=false
    var cards=false
    var limit:Int {max(0,min(60,minutes))*60}
}

struct ShortItem:Codable,Equatable,Identifiable {
    var id=newID()
    let owner,space,note,block:String
    let revision:Int
    let title,source:String
    let format:ShortFormat
    let prompt:String
    var seconds:Int
    var choices:[String]=[]
    var expected:String?
    var rule:ExerciseRule?
    var question:SectionBlock?
    var evidence:SectionBlock?
    var reference:String?
    var citedDigest:String?
    var made=Date()
    var valid:Bool {
        guard rule==nil || format.practice,revision>0,UUID(uuidString:id) != nil,!source.isEmpty,source.utf16.count<=100_000,
              !prompt.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty,prompt.utf16.count<=1000,(15...3600).contains(seconds) else {return false}
        switch format {
        case .headline:return Set(choices).count==2 && choices.count==2 && choices.allSatisfy{!$0.isEmpty && $0 != title && $0.utf16.count<=200}
        case .card,.exercise:return expected?.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty==false && (expected?.utf16.count ?? 0)<=6000
        case .citation:return evidence?["claim"]?.string != nil && evidence?["revision"]?.string != nil && reference?.isEmpty==false
        case .explanation:return true
        }
    }
    init?(account:Account,note n:Note,block key:String,format:ShortFormat,prompt:String,seconds:Int,
          choices:[String]=[],expected:String?=nil,rule:ExerciseRule?=nil,question:SectionBlock?=nil,claim:Claim?=nil) {
        guard account.notes.contains(where:{$0.id==n.id && $0.space==n.space && $0.revision==n.revision &&
                  $0.title==n.title && $0.textBlock(key)?.text==n.textBlock(key)?.text}),
              account.spaces.contains(where:{$0.id==n.space}),let text=n.textBlock(key)?.text,!text.isEmpty else {return nil}
        owner=account.owner;space=n.space;note=n.id;title=n.title;source=text;block=key;revision=n.revision
        self.format=format;self.prompt=prompt.trimmingCharacters(in:.whitespacesAndNewlines);self.seconds=seconds
        self.choices=choices.map{$0.trimmingCharacters(in:.whitespacesAndNewlines)}
        self.expected=expected;self.rule=rule;self.question=question
        if let claim {
            guard claim.space==space,claim.note==note,claim.block==block,claim.cited==claim.current,
                  let file=claim.source["file"]?.string,let reading=claim.before else {return nil}
            evidence=["file":.string(file),"claim":.string(claim.id),"revision":.string(claim.cited)]
            citedDigest=claim.beforeDigest
            reference=[claim.fileName ?? "Source",reading.label,reading.where].joined(separator:" · ")
        }
        guard valid else {return nil}
    }
    func visible(in book:Notebook)->Bool {
        book.account?.owner==owner && book.account?.spaces.contains(where:{$0.id==space})==true && book.note(note)?.space==space
    }
    func problem(in book:Notebook,offline:Bool)->String? {
        guard visible(in:book),let n=book.note(note) else {return "The note is unavailable here."}
        if book.draft(note) != nil {return "Save the draft first."}
        if n.revision != revision {return "The note changed. Review both versions."}
        if let e=evidence {
            guard let ref=sourceClaim(in:book),["valid","kept"].contains(ref.state),
                  ref.cited==e["revision"]?.string,ref.current==ref.cited,
                  let file=book.account?.library?.files?.first(where:{$0.space==space && $0.file==e["file"]?.string}),
                  file.revision==ref.cited,citedDigest==nil || file.digest==citedDigest else {
                return String(localized:"The cited source changed. Open the comparison.")
            }
            if offline {return "Reconnect to check the current file."}
        }
        return nil
    }
    var reason:String {
        if question != nil {return "An open question and its exact passage are ready."}
        if format == .citation {return "The saved citation and its reading are available."}
        if format.practice {return "The prompt, answer and source are on this device."}
        return "The source and destination are on this device."
    }
}

struct ShortPlan {
    var selected:[ShortItem]=[]
    var reasons:[String:Int]=[:]
    var reserved=0
    let requested:ShortRequest
    init(_ request:ShortRequest,book:Notebook,note:String?=nil,block:String?=nil) {
        requested=request
        let available=book.spare.items.filter{item in
            request.selected.contains(item.space) && (note==nil || item.note==note) &&
                (block==nil || item.block==block) && item.visible(in:book)
        }
        // A request is a snapshot. Open questions come first, then short
        // complete tasks. No new work is fetched when the last item is done.
        let ordered=available.sorted{a,b in
            if (a.question != nil) != (b.question != nil) {return a.question != nil}
            if a.seconds != b.seconds {return a.seconds<b.seconds}
            return a.made<b.made
        }
        for item in ordered {
            let problem:String?
            if request.cards && item.format != .card {continue}
            if let blocked=item.problem(in:book,offline:request.offline) {problem=blocked}
            else if request.input == .voice && item.format != .explanation {problem="This item needs a typed answer or a choice."}
            else if item.seconds+reserved>request.limit {problem="Needs more time."}
            else if selected.count >= (request.cards ? 3:5) {problem="Outside this short list."}
            else {problem=nil}
            if let problem {reasons[problem,default:0]+=1}
            else {selected.append(item);reserved+=item.seconds}
        }
    }
}

struct ShortTurn:Codable,Equatable,Identifiable {
    enum Result:String,Codable {
        case ready,skipped,abandoned,kept,waiting,submitted,recalled,missed
        var label:String {
            switch self {
            case .ready:return "Available"
            case .waiting:return "Waiting to sync"
            case .submitted:return "Sent to review"
            case .recalled:return "Remembered"
            case .missed:return "Try again"
            case .kept:return "Kept as written"
            case .abandoned:return "Stopped early"
            case .skipped:return "Skipped"
            }
        }
    }
    let item:ShortItem
    var id:String {item.id}
    var result:Result = .ready
    var response=""
    var rewrite=""
    var recording:String?
    var revealed=false
    var check:ExerciseCheck?
    var seconds=0
    var decision:String?
    var attempted:Bool {!response.isEmpty || !rewrite.isEmpty || recording != nil || revealed}
    func proposal(clip:String?=nil)throws->SectionBlock {
        let words=response.trimmingCharacters(in:.whitespacesAndNewlines)
        let edit=rewrite.trimmingCharacters(in:.whitespacesAndNewlines)
        guard !item.format.practice,item.valid,!words.isEmpty || clip != nil,words.utf16.count<=6000,edit.utf16.count<=100_000,
              item.format != .headline || item.choices.contains(words) else {throw CarryIssue.unconfirmed}
        let target:Value = .object(["note":.string(item.note),"revision":.int(item.revision)])
        var answer:SectionBlock=["item":.string(item.id),"format":.string(item.format.rawValue),"block":.string(item.block),
            "prompt":.string(item.prompt),"response":.string(words),"seconds":.int(min(seconds,86400))]
        answer["clip"]=clip.map(Value.string)
        answer["thread"]=item.question.map(Value.object)
        answer["evidence"]=item.evidence.map(Value.object)
        var effect:SectionBlock=["target":target]
        if item.format == .headline || (!edit.isEmpty && edit != item.source && item.format == .explanation) {
            effect["kind"] = .string("edit");effect["block"] = .string(item.block)
            effect["text"] = .string(item.format == .headline ? words:edit)
            if item.format == .headline {effect["field"] = .string("title")}
        } else {
            effect["kind"] = .string("warning")
            effect["detail"] = .string(item.format == .citation ? "Check the cited evidence beside the answer.":"Read the answer alongside its original passage.")
        }
        return ["kind":.string("prepare"),"proposal":.object(["source":target,"effect":.object(effect),
               "answer":.object(answer),"summary":.string(item.format.label+" · "+String(item.title.prefix(80)))])]
    }
}

struct ShortSession:Codable,Identifiable {
    var id=newID()
    var request:ShortRequest
    var turns:[ShortTurn]
    var since:Date?
    var created:Date
    var finished:Date?
    var budget:Int?
    var packID:String?
    var current:Int? {turns.firstIndex{$0.result == .ready}}
    var paused:Bool {since==nil && current != nil}
    var spent:Int {turns.reduce(0){$0+$1.seconds}}
    func remaining(_ now:Date)->Int {max(0,min(request.limit,budget ?? request.limit)-spent-max(0,Int(now.timeIntervalSince(since ?? now))))}
    init(_ plan:ShortPlan,at now:Date=Date()) {
        request=plan.requested;turns=plan.selected.map{ShortTurn(item:$0)};since=now;created=now
    }
    mutating func pause(_ now:Date=Date()) {
        if let since,let i=current {turns[i].seconds+=max(0,min(86400,Int(now.timeIntervalSince(since))))}
        since=nil
    }
    mutating func complete(_ result:ShortTurn.Result,at now:Date=Date()) {
        guard let i=current else {return}
        if turns[i].item.rule != nil,[ShortTurn.Result.missed,.recalled].contains(result) {
            guard let checked=turns[i].checkedAnswer,checked.result==result else {return}
        }
        pause(now)
        turns[i].result=result
        if current==nil {finished=now}
        else {since=now}
    }
    mutating func another(at now:Date=Date()) {
        guard let i=current,turns.indices.contains(i+1) else {return}
        pause(now)
        let prior=turns.remove(at:i);turns.append(prior)
        since=now
    }
}

struct ShortSubmission:Codable,Equatable,Identifiable {
    var id=newID()
    let owner:String
    var device:String
    let space,session,item:String
    let command:SectionBlock
    let clip:String?
    var problem:String?
    var call:DecisionCall {DecisionCall(owner:owner,operation:id,space:space,command:command)}
}
struct ShortJournal:Codable {
    let owner:String
    var items:[ShortItem]=[]
    var runs:[ShortSession]=[]
    var pending:[ShortSubmission]=[]
    var active:ShortSession? {runs.first?.finished==nil ? runs.first:nil}
    func valid(for account:Account?)->Bool {
        owner==account?.owner && items.allSatisfy{$0.owner==owner && $0.valid} &&
            runs.allSatisfy{$0.turns.allSatisfy{$0.item.owner==owner && $0.item.valid}} &&
            pending.allSatisfy{$0.owner==owner && $0.command.kind=="prepare" &&
                $0.command["proposal"]?.object["answer"]?.object["item"]?.string==$0.item}
    }
}

extension Notebook {
    var spare:ShortJournal {
        get {spareStore ?? ShortJournal(owner:owner)}
        set {spareStore=newValue}
    }
    mutating func planShortWork(_ request:ShortRequest,expected:[ShortItem]?=nil,at date:Date=Date())throws {
        guard spare.active==nil,spare.valid(for:account) else {throw CarryIssue.unconfirmed}
        let plan=ShortPlan(request,book:self)
        guard !plan.selected.isEmpty,expected==nil || plan.selected==expected else {
            throw CarryIssue.service("changed",String(localized:"That option changed. Check the list again."))
        }
        spare.runs.insert(ShortSession(plan,at:date),at:0)
    }
    mutating func submitShortWork(_ id:String,audio:CaptureBody?=nil,at now:Date=Date())throws {
        guard let account,spare.valid(for:account),var active=spare.active,let i=active.current,
              active.turns[i].id==id,active.turns[i].item.visible(in:self) else {throw CarryIssue.wrongAccount}
        active.pause(now)
        let turn=active.turns[i]
        guard !turn.item.format.practice else {throw CarryIssue.unconfirmed}
        var clip:String?
        if let audio {
            guard turn.recording != nil,audio.supported else {throw CarryIssue.unconfirmed}
            let capture=QueuedClip(account:account,title:"Spoken answer",origin:"microphone",body:audio,space:turn.item.space)
            clip=capture.id
            _=try turn.proposal(clip:clip)
            localCaptures=clips+[capture]
        }
        let command=try turn.proposal(clip:clip)
        let entry=ShortSubmission(owner:owner,device:account.device,space:turn.item.space,session:active.id,
                                  item:id,command:command,clip:clip)
        active.complete(.waiting,at:now)
        spare.pending.append(entry)
        spare.runs[0]=active
        spare.items.removeAll{$0.id==id}
    }
    mutating func acceptShortWork(_ waiting:ShortSubmission,reply:Reply)throws {
        guard let account,let data=reply.data,data.owner==owner,data.device==account.device,
              waiting.device==account.device,waiting.owner==owner,spare.pending.contains(waiting),
              let receipt=reply.receipt,let key=receipt.decision,receipt.operation==waiting.id,receipt.space==waiting.space,
              let decision=data.library?.decisions?.first(where:{$0.id==key && $0.owner==owner && $0.space==waiting.space}),
              decision.proposal["answer"]?.object["item"]?.string==waiting.item,
              let run=spare.runs.firstIndex(where:{$0.id==waiting.session}),
              let turn=spare.runs[run].turns.firstIndex(where:{$0.id==waiting.item}) else {throw CarryIssue.unconfirmed}
        try accept(data)
        spare.runs[run].turns[turn].decision=key
        spare.runs[run].turns[turn].result = .submitted
        spare.pending.removeAll{$0.id==waiting.id}
    }
}
