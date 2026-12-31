import Foundation

extension PracticeCard {
    var format:String {
        switch style {
        case "check":return "Quick check"
        case "exercise":return "Worked exercise"
        case "loop":return "Second Try"
        default:return "Flashcard"
        }
    }
    var dueText:String {next.asDate.formatted(date:.abbreviated,time:.shortened)}
    var summary:String {
        if let problem {return problem}
        if state=="excluded" {return "Excluded by you"}
        if needsJudgment {return "Compare your answer"}
        if mastered {return "Two fresh examples checked"}
        if attempts.last?.edition==edition,attempts.last?.outcome=="missed" {return "Try a fresh example"}
        return format
    }
    func checkMaterial(_ b:Notebook,now:Date)throws {
        guard eligible(in:b,now:now),let r=round,r.edition==edition,!r.prompt.isEmpty,!r.expected.isEmpty,
              !r.explanation.isEmpty,let quote=excerpt,!quote.isEmpty else {throw PackIssue.stale}
        if marker==nil {
            guard let n=b.note(note),let key=source["block"]?.string,
                  let start=source["start"]?.integer,let end=source["end"]?.integer,
                  LectureValue(revision:revision,passage:.init(block:key,start:start,end:end)).selected(n)==quote else {throw PackIssue.stale}
        } else if b.marker(marker)?.lesson?.source.text != quote {throw PackIssue.stale}
        if r.check=="loop" {_=try LoopPlan().run(r.tests ?? [])}
        else if !["numeric","words"].contains(r.check) {throw PackIssue.stale}
    }
}

extension Notebook {
    func exams(for space:String,after now:Date=Date())->[AgendaOccurrence] {
        let period=DateInterval(start:now,duration:366*86400)
        return events.filter{$0.space==space}.flatMap{$0.occurrences(in:period,zone:.current)}
            .filter{$0.value.kind == .exam && !$0.value.private && $0.state == .open && $0.when>now}
            .sorted{$0.when<$1.when}
    }
    func keptLessons(_ action:String)->[LessonPost] {
        (school.held ?? []).filter{v in v.call.owner==owner && v.call.action==action && note(v.call.note)?.space==v.call.space &&
            account?.spaces.contains(where:{$0.id==v.call.space})==true}
    }
    func practiceSet(space:String?,minutes:Int,count:Int,early:Bool,now:Date=Date())->PracticeSession {
        var session=PracticeSession(selected:[],started:now,minutes:min(60,max(minutes,1)))
        let end=session.stop(in:self)
        let budget=Int(end.timeIntervalSince(now))/60
        var used=0
        let queue=practiceCards.filter { item in
            (space==nil || item.space==space) && (early || item.next<=now.alertMS) &&
            item.eligible(in:self,now:now) && waitingLesson(item.id)==nil
        }.sorted(by:PracticePlan.priority)
        for item in queue where used+item.minutes<=budget && session.selected.count<max(1,min(20,count)) {
            if let due=item.deadline,now.addingTimeInterval(Double(used+item.minutes)*60)>due.asDate {continue}
            session.selected.append(.init(card:item.id,version:item.version))
            used+=item.minutes
        }
        return session
    }
}

extension LectureMarker {
    var practiceSource:SectionBlock {
        var src:SectionBlock=["kind":.string("lecture"),"marker":.string(id),"edition":.int(edition)]
        if let miss=attempts.last(where:{$0.edition==edition && $0.outcome=="missed"}) {src["mistake"] = .string(miss.id)}
        return src
    }
}
extension AgendaOccurrence {
    var examRef:ExamRef {ExamRef(entry:entry,version:version,index:index)}
}
extension Desk {
    func showPractice(card:String?=nil,space:String?=nil) {
        guard !locked,account != nil else {return}
        practiceSpace=space ?? book.card(card)?.space
        practiceSelection=card;panel = .practice
    }
    @discardableResult
    func makePractice(_ note:Note,source:SectionBlock,style:String,difficulty:String,exam:ExamRef?=nil)->Bool {
        let id=newID()
        var cmd:SectionBlock=["kind":.string("make"),"card":.string(id),"version":.int(0),"source":.object(source),
                              "style":.string(style),"difficulty":.string(difficulty)]
        if let exam {cmd["exam"] = .object(exam.fields)}
        guard changeBook({b in
            guard b.note(note.id)?.revision==note.revision,b.draft(note.id)==nil else {throw CarryIssue.unconfirmed}
            try b.queueLesson("practice",space:note.space,note:note.id,command:cmd)
        }) else {return false}
        showPractice(card:id,space:note.space)
        Task {await refresh(quiet:true)}
        return true
    }
    @discardableResult
    func postPractice(_ card:PracticeCard,_ kind:String,_ fields:SectionBlock=[:])->Bool {
        var cmd=fields
        cmd["kind"] = .string(kind);cmd["card"] = .string(card.id);cmd["version"] = .int(card.version)
        guard changeBook({b in
            guard b.card(card.id)==card else {throw CarryIssue.service("changed","Practice changed. Check the latest version.")}
            try b.queueLesson("practice",space:card.space,note:card.note,command:cmd)
        }) else {return false}
        Task {await refresh(quiet:true)}
        return true
    }
    @discardableResult
    func checkPractice(_ card:PracticeCard,choice:SectionBlock,seconds:Int)->Bool {
        guard changeBook({try $0.answerCard(card,choice:choice,seconds:seconds)}) else {return false}
        Task {await refresh(quiet:true)}
        return true
    }
}
