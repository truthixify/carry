import Foundation

// Unchecked work stays in the protected notebook. It is never a pending
// service operation until the learner actually checks the answer.
struct PracticeDraft:Codable,Equatable {
    let owner,space,note,card:String
    let version,edition,round:Int
    let program:Bool
    var answer:String
    var loop:LoopPlan
    init(_ card:PracticeCard,owner:String,answer:String="",loop:LoopPlan=LoopPlan()) {
        self.owner=owner;self.card=card.id;space=card.space;note=card.note;version=card.version
        edition=card.edition;round=card.round?.number ?? 0
        program=card.round?.check=="loop";self.answer=answer;self.loop=loop
    }
    var fields:SectionBlock {
        program ? ["kind":.string("loop"),"program":.object(loop.fields)] :
            ["kind":.string("text"),"text":.string(answer)]
    }
    func sameDestination(_ latest:PracticeCard,owner:String)->Bool {
        self.owner==owner && space==latest.space && note==latest.note && card==latest.id
    }
    func current(_ latest:PracticeCard,owner:String)->Bool {
        sameDestination(latest,owner:owner) && latest.version==version && latest.edition==edition &&
            latest.round?.number==round && program==(latest.round?.check=="loop")
    }
}

extension Notebook {
    func practiceDraft(_ card:PracticeCard)->PracticeDraft? {
        guard self.card(card.id)==card,let saved=school.drafts?[card.id],saved.sameDestination(card,owner:owner) else {return nil}
        return saved
    }

    mutating func savePracticeDraft(_ value:PracticeDraft,replace:PracticeDraft?=nil,at now:Date=Date())throws {
        guard let card=card(value.card),value.current(card,owner:owner),card.eligible(in:self,now:now),
              (account?.offlineUntil ?? 0)>now.alertMS,waitingLesson(card.id)==nil,!card.needsJudgment,
              value.answer.utf16.count<=2000 else {throw CarryIssue.unconfirmed}
        if let old=school.drafts?[card.id],!old.current(card,owner:owner) {
            guard replace==old,old.sameDestination(card,owner:owner),old.program==value.program else {
                throw CarryIssue.service("changed",String(localized:"Check your earlier answer before using it here."))
            }
        }
        if !value.program && value.answer.isEmpty {school.drafts?[card.id]=nil;return}
        if school.drafts==nil {school.drafts=[:]}
        school.drafts?[card.id]=value
    }

    mutating func clearPracticeDraft(_ draft:PracticeDraft)throws {
        guard let card=card(draft.card),practiceDraft(card)==draft else {throw CarryIssue.unconfirmed}
        school.drafts?[card.id]=nil
    }
}

extension PracticeSession {
    var plannedEnd:Date {started.addingTimeInterval(Double(minutes)*60)}

    // Calculate against the same original start on each refresh. A new
    // appointment can shorten the session but can never extend its limit.
    func stop(in book:Notebook,zone:TimeZone = .current)->Date {
        guard (1...60).contains(minutes) else {return started}
        let interval=DateInterval(start:started,end:plannedEnd)
        let fixed=book.events.flatMap{$0.occurrences(in:interval,zone:zone)}.filter{
            $0.blocksTime && $0.value.start.minute != nil && $0.value.kind != .session &&
            ($0.value.kind.usuallyFixed || $0.value.fixed)
        }
        return max(started,fixed.map(\.when).min() ?? plannedEnd)
    }

    enum Status:Equatable {
        case available,draft,passed,saved,attention,changed,missing,correct,missed,compare,prior
        var accepted:Bool {[.correct,.missed,.compare,.prior].contains(self)}
        var title:String {
            switch self {
            case .available:return String(localized:"Ready to answer")
            case .draft:return String(localized:"Unfinished answer here")
            case .passed:return String(localized:"Passed for this session")
            case .saved:return String(localized:"Checked here · waiting for sync")
            case .attention:return String(localized:"Review unsent answer")
            case .changed:return String(localized:"Question or schedule changed")
            case .missing:return String(localized:"Question unavailable")
            case .correct:return String(localized:"Correct · synced")
            case .missed:return String(localized:"Missed · synced")
            case .compare:return String(localized:"Compare your answer")
            case .prior:return String(localized:"Earlier edition · excluded from progress")
            }
        }
    }
    struct Row:Identifiable {
        let id:String
        let number:Int
        let status:Status
        let card:PracticeCard?
    }
    func report(in book:Notebook,at now:Date=Date())->[Row] {
        let pending=book.school.pending,held=book.school.held ?? []
        return selected.enumerated().map {index,pick in
            let card=book.card(pick.card)
            func row(_ status:Status)->Row {Row(id:pick.card,number:index+1,status:status,card:card)}
            guard let card else {return row(.missing)}
            if let id=pick.operation {
                if let a=card.attempts.first(where:{$0.id==id}) {
                    guard a.edition==card.edition else {return row(.prior)}
                    return row(a.outcome=="correct" ? .correct:a.outcome=="missed" ? .missed:.compare)
                }
                if let post=pending.first(where:{$0.id==id && $0.target==card.id && $0.call.owner==book.owner}) {
                    return row(post.problem==nil ? .saved:.attention)
                }
                if held.contains(where:{$0.id==id && $0.target==card.id && $0.call.owner==book.owner}) {return row(.attention)}
                return row(.changed)
            }
            if skipped.contains(pick.card) {return row(.passed)}
            guard card.version==pick.version,card.eligible(in:book,now:now),book.waitingLesson(card.id)==nil else {return row(.changed)}
            return row(book.practiceDraft(card) != nil ? .draft:.available)
        }
    }
}
