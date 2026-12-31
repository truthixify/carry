import Foundation

// An offer belongs to the active device and the original list. A sync or
// a change in input can invalidate it while the person reads the prompt.
struct ShortAlternative:Identifiable,Equatable {
    let session,device,from:String
    let item:ShortItem
    let request:ShortRequest
    let seconds:Int
    var id:String {item.id}
}

struct ShortDraftRequest:Identifiable,Equatable {
    let session,device:String
    let turn:ShortTurn
    var id:String {session+"."+turn.id}
}

extension ShortJournal {
    var recordings:Set<String> {
        Set(runs.flatMap{$0.turns.compactMap(\.recording)})
    }
}

extension ShortItem {
    func sourceClaim(in book:Notebook)->Claim? {
        guard let evidence,let claim=evidence["claim"]?.string,let file=evidence["file"]?.string,
              visible(in:book) else {return nil}
        return book.account?.library?.claims?.first{
            $0.id==claim && $0.space==space && $0.note==note && $0.block==block && $0.source["file"]?.string==file
        }
    }
}

extension ShortSession {
    init(resuming turn:ShortTurn,request:ShortRequest,at now:Date) {
        self.request=request
        self.request.selected=[turn.item.space]
        self.request.minutes=max(1,(turn.item.seconds+59)/60)
        turns=[turn];since=now;created=now
    }

    mutating func shorten(to seconds:Int,at now:Date=Date())throws {
        let running=since != nil
        guard current != nil,seconds>=60,seconds<remaining(now) else {throw CarryIssue.unconfirmed}
        pause(now)
        budget=spent+seconds
        if running {since=now}
    }

    func alternatives(in book:Notebook,offline:Bool,at now:Date=Date())->[ShortAlternative] {
        guard let account=book.account,book.spare.active?.id==id,let i=current,!paused else {return []}
        let left=remaining(now)
        return turns.compactMap{turn in
            let item=turn.item
            guard turn.result == .ready,turn.id != turns[i].id,
                  request.selected.contains(item.space),item.valid,item.owner==account.owner,
                  !request.cards || item.format == .card,
                  request.input != .voice || item.format == .explanation,
                  item.problem(in:book,offline:offline || request.offline)==nil,
                  !book.spare.pending.contains(where:{$0.item==item.id}) else {return nil}
            let needed=max(15,item.seconds-turn.seconds)
            guard needed<=left else {return nil}
            return ShortAlternative(session:id,device:account.device,from:turns[i].id,item:item,request:request,seconds:needed)
        }
    }
}

extension Notebook {
    mutating func chooseShortWork(_ offer:ShortAlternative,offline:Bool,at now:Date=Date())throws {
        guard var active=spare.active,active.alternatives(in:self,offline:offline,at:now).contains(offer),
              let i=active.current,let chosen=active.turns.firstIndex(where:{$0.id==offer.item.id}),chosen>i else {
            throw CarryIssue.unconfirmed
        }
        active.pause(now)
        let selected=active.turns.remove(at:chosen)
        let before=active.turns.remove(at:i)
        active.turns.insert(selected,at:i)
        active.turns.append(before)
        active.since=now
        spare.runs[0]=active
    }

    // Only the most recent attempt is resumable. The completed list keeps
    // its own outcome and time, and an explicit return starts just this item.
    func savedShortDraft(session:String,item:String)->ShortDraftRequest? {
        guard let account,spare.owner==account.owner,spare.active==nil,
              let last=spare.runs.first(where:{$0.turns.contains(where:{$0.id==item && $0.attempted})}),
              last.id==session,last.finished != nil,
              let turn=last.turns.first(where:{$0.id==item}),turn.attempted,
              [.skipped,.abandoned].contains(turn.result),turn.decision==nil,
              !spare.pending.contains(where:{$0.item==item}),turn.item.visible(in:self),
              spare.items.contains(turn.item) else {return nil}
        return ShortDraftRequest(session:session,device:account.device,turn:turn)
    }

    mutating func resumeShortDraft(_ saved:ShortDraftRequest,at now:Date=Date())throws {
        guard savedShortDraft(session:saved.session,item:saved.turn.id)==saved,
              let previous=spare.runs.first(where:{$0.id==saved.session}) else {throw CarryIssue.unconfirmed}
        var turn=saved.turn
        turn.result = .ready
        turn.seconds=0
        spare.runs.insert(ShortSession(resuming:turn,request:previous.request,at:now),at:0)
    }
}
