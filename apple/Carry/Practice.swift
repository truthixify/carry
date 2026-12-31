import Foundation

struct LoopPlan:Codable,Equatable {
    var start=0
    var limit = -1
    var step="add"
    var fields:SectionBlock {["start":.int(start),"limit":.int(limit),"step":.string(step)]}
    func run(_ inputs:[[Int]])throws->[LoopCheck] {
        guard [0,1].contains(start),(-1...1).contains(limit),["add","subtract","count"].contains(step),
              inputs.count==4,inputs.allSatisfy({$0.count<=20 && $0.allSatisfy{(-10_000...10_000).contains($0)}}) else {throw CarryIssue.unconfirmed}
        return inputs.map{input in
            let expected=input.reduce(0,+)
            var index=start,result=0
            while index<input.count+limit {
                guard input.indices.contains(index) else {return LoopCheck(input:input,expected:expected,problem:"Read past the last element")}
                result += step=="count" ? 1:step=="subtract" ? -input[index]:input[index]
                index+=1
            }
            return LoopCheck(input:input,expected:expected,actual:result)
        }
    }
}
struct LoopCheck:Codable,Equatable {
    let input:[Int]
    let expected:Int
    var actual:Int?
    var problem:String?
    var passed:Bool {expected==actual && problem==nil}
}
struct PracticeRound:Codable,Equatable {
    let edition,number:Int
    let concept,prompt,expected,explanation,check,origin:String
    var example:String?
    var tests:[[Int]]?
    func localCheck(_ choice:SectionBlock)throws->PracticeFeedback {
        if check=="loop",let p=choice["program"]?.object,let tests {
            let plan=try JSONDecoder().decode(LoopPlan.self,from:JSONEncoder().encode(p))
            let checks=try plan.run(tests)
            return PracticeFeedback(outcome:checks.allSatisfy(\.passed) ? "correct":"missed",checks:checks)
        }
        guard check != "loop",let text=choice["text"]?.string?.trimmingCharacters(in:.whitespacesAndNewlines),
              !text.isEmpty,text.utf16.count<=2000 else {throw CarryIssue.unconfirmed}
        if check=="numeric" {
            let n=text.hasSuffix("%") ? String(text.dropLast()):text
            guard n.range(of:#"^[+-]?(?:\d{1,12}\.?\d{0,8}|\.\d{1,8})$"#,options:.regularExpression) != nil,
                  let input=Double(n),let answer=Double(expected) else {return PracticeFeedback(outcome:"compare")}
            return PracticeFeedback(outcome:abs(input-answer)<1e-8 ? "correct":"missed")
        }
        func words(_ s:String)->[String] {
            s.precomposedStringWithCompatibilityMapping.lowercased().split{!$0.isLetter && !$0.isNumber}.map(String.init)
        }
        func normalized(_ s:String)->[String] {
            let parts=words(s)
            return parts.count>1 && ["a","an","the"].contains(parts[0]) ? Array(parts.dropFirst()):parts
        }
        if normalized(text)==normalized(expected){return PracticeFeedback(outcome:"correct")}
        let common=Set("a an and as at be by do does did for from get how i in is it me of on or the that this to what when where which why with you".split(separator:" ").map(String.init))
        func relevant(_ s:String)->Set<String> {Set(words(s).filter{$0.utf16.count>1 && !common.contains($0)})}
        let shared=relevant(text).intersection(relevant(expected))
        return PracticeFeedback(outcome:origin=="edited" || words(text).count>words(expected).count+2 || !shared.isEmpty ? "compare":"missed")
    }
}
struct PracticeFeedback:Codable,Equatable {
    let outcome:String
    var checks:[LoopCheck]?
}
struct PracticeAttempt:Codable,Equatable,Identifiable {
    let id:String
    let at:Int64
    let seconds,edition,round:Int
    let choice:SectionBlock
    let outcome,feedback:String
    var prompt,expected:String?
    var checks:[LoopCheck]?
    var judged:Int64?
}
struct ExamRef:Codable,Equatable {
    let entry:String
    let version,index:Int
    var fields:SectionBlock {["entry":.string(entry),"version":.int(version),"index":.int(index)]}
    var id:String {entry+"-"+String(index)}
}
struct PracticeCard:Codable,Identifiable,Equatable {
    struct History:Codable,Equatable {
        let at,next:Int64
        let action:String
        let edition:Int
        var prompt,expected:String?
    }
    let id,space,note:String
    let version,revision,edition:Int
    let style,difficulty,state,title,reason:String
    let source:SectionBlock
    let exam:ExamRef?
    let deadline:Int64?
    let next:Int64
    let streak:Int
    let mastered:Bool
    let attempts:[PracticeAttempt]
    let history:[History]
    var problem,excerpt:String?
    var round:PracticeRound?
    var marker:String? {source["marker"]?.string}
    var name:String {round?.concept ?? title}
    var minutes:Int {
        let typical=style=="loop" ? 4:style=="exercise" ? 3:style=="check" ? 2:1
        return max(1,typical+(difficulty=="short" ? -1:difficulty=="stretch" ? 2:0))
    }
    var needsJudgment:Bool {attempts.last?.edition==edition && attempts.last?.outcome=="compare"}
    func eligible(in book:Notebook,now:Date=Date())->Bool {
        guard state=="active",round != nil,(deadline ?? Int64.max)>now.alertMS,
              book.note(note)?.space==space,book.note(note)?.revision==revision,book.draft(note)==nil,
              book.account?.spaces.contains(where:{$0.id==space})==true else {return false}
        if let exam {
            guard let series=book.events.first(where:{$0.id==exam.entry && $0.space==space && $0.version==exam.version}),
                  let event=series.occurrence(exam.index,in:.current),event.state == .open,event.value.kind == .exam,!event.value.private else {return false}
        }
        if let marker {
            guard let linked=book.marker(marker),linked.current(in:book),linked.lesson?.edition==source["edition"]?.integer else {return false}
        }
        return true
    }
}
struct PracticeSession:Codable {
    struct Pick:Codable {let card:String;let version:Int;var operation:String?}
    var selected:[Pick]
    var started=Date()
    let minutes:Int
    var skipped:[String]=[]
    func remaining(_ now:Date)->Int {max(0,minutes*60-Int(max(0,now.timeIntervalSince(started))))}
    func current(_ book:Notebook,now:Date,end:Date?=nil)->PracticeCard? {
        guard remaining(now)>0,now<(end ?? stop(in:book)) else {return nil}
        for pick in selected where !skipped.contains(pick.card) && pick.operation==nil {
            if let c=book.card(pick.card),c.version==pick.version,c.eligible(in:book,now:now),book.waitingLesson(c.id)==nil {return c}
        }
        return nil
    }
}
struct PracticePlan {
    struct Assignment:Identifiable {
        let card:PracticeCard
        let time:Date
        let overdue:Bool
        var id:String {card.id}
    }
    var work:[Assignment]=[]
    var unplaced:[PracticeCard]=[]
    static func priority(_ a:PracticeCard,_ b:PracticeCard)->Bool {
        func last(_ c:PracticeCard)->String? {c.attempts.last?.edition==c.edition ? c.attempts.last?.outcome:nil}
        let left=a.deadline ?? Int64.max,right=b.deadline ?? Int64.max
        if left != right {return left<right}
        if a.mastered != b.mastered {return !a.mastered}
        if last(a)=="missed" && last(b) != "missed" {return true}
        if last(b)=="missed" && last(a) != "missed" {return false}
        return (a.next,a.id)<(b.next,b.id)
    }
    let capacity:Int
    init(_ book:Notebook,minutes:Int,space:String?=nil,now:Date=Date(),zone:TimeZone = .current,horizon:Int=14) {
        capacity=min(240,max(1,minutes))
        let calendar=Calendar.agenda(zone),prefs=book.dayPreferences
        let start=calendar.startOfDay(for:now)
        let days=min(60,max(1,horizon))
        let end=calendar.date(byAdding:.day,value:days,to:start) ?? now
        let events=book.events.flatMap{$0.occurrences(in:DateInterval(start:start,end:end),zone:zone)}.filter(\.blocksTime)
        var pending=book.practiceCards.filter {c in
            (space==nil || c.space==space) && c.eligible(in:book,now:now) && book.waitingLesson(c.id)==nil && c.next.asDate<end
        }
        pending.sort(by:Self.priority)
        for index in 0..<days where !pending.isEmpty {
            guard let date=calendar.date(byAdding:.day,value:index,to:start) else {continue}
            let day=calendar.dayKey(date)
            let window=DayPlan(book,day:day,zone:zone,now:now).interval
            var budget=capacity
            var placed=Set<String>()
            let busy=events.filter{$0.when<window.end && $0.end>window.start}.map{WorkSlot($0.when,$0.end)}
            var gaps=window.gaps(busy,buffer:prefs.between)
            for card in pending where card.minutes<=budget {
                let starts=max(card.next.asDate,now)
                let latest=card.deadline?.asDate ?? end
                guard let i=gaps.firstIndex(where:{$0.clipped(starts,latest).minutes>=card.minutes}) else {continue}
                let actual=gaps[i].clipped(starts,latest).span(card.minutes)
                let earlier=gaps[i]
                gaps[i]=WorkSlot(actual.end,earlier.end)
                if actual.start>earlier.start {gaps.insert(WorkSlot(earlier.start,actual.start),at:i)}
                work.append(Assignment(card:card,time:actual.start,overdue:card.next.asDate<start))
                placed.insert(card.id);budget-=card.minutes
            }
            pending.removeAll{placed.contains($0.id)}
        }
        unplaced=pending;work.sort{$0.time<$1.time}
    }
}
extension Notebook {
    var practiceCards:[PracticeCard] {
        (account?.library?.practice ?? []).filter{v in note(v.note)?.space==v.space && account?.spaces.contains(where:{$0.id==v.space})==true}
    }
    func card(_ id:String?)->PracticeCard? {practiceCards.first{$0.id==id}}
    func matchingPractice(_ marker:LectureMarker)->PracticeCard? {
        practiceCards.first{$0.marker==marker.id && $0.source["edition"]?.integer==marker.edition && $0.style=="check"}
    }
    mutating func answerCard(_ c:PracticeCard,choice:SectionBlock,seconds:Int,now:Date=Date())throws {
        guard c==card(c.id),c.eligible(in:self,now:now),let round=c.round,!c.needsJudgment,(account?.offlineUntil ?? 0)>now.alertMS else {
            throw CarryIssue.service("changed","Check the current source, exam and access before answering.")
        }
        if let draft=school.drafts?[c.id] {
            guard draft.current(c,owner:owner),draft.fields==choice else {throw CarryIssue.unconfirmed}
        }
        try c.checkMaterial(self,now:now)
        let feedback=try round.localCheck(choice)
        try queueLesson("practice",space:c.space,note:c.note,command:[
            "kind":.string("answer"),"card":.string(c.id),"version":.int(c.version),"round":.int(round.number),
            "choice":.object(choice),"seconds":.int(max(0,min(86400,seconds)))])
        let last=school.pending.count-1
        school.pending[last].check=feedback
        school.drafts?[c.id]=nil
        if var session=school.session,session.started<=now,now<session.stop(in:self),!session.skipped.contains(c.id),
           let index=session.selected.firstIndex(where:{$0.card==c.id && $0.version==c.version && $0.operation==nil}) {
            session.selected[index].operation=school.pending[last].id
            school.session=session
        }
    }
}
