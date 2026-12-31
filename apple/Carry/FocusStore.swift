import Foundation

struct PendingFocus:Codable,Equatable,Identifiable {
    let device:String
    let call:FocusCall
    let projected:FocusRecord?
    var problem:String?
    // Store the occurrence that was on screen. A new schedule can arrive
    // before an offline control receives its acknowledgement.
    var original:AgendaStamp?
    var id:String {call.operation}
}

struct FocusStore:Codable {
    let owner:String?
    var local:[FocusRecord]=[]
    var waiting:[PendingFocus]=[]
    var anchor:FocusAnchor?
    var anchoredID:String?
    var notice:String?
    var carried:[FocusRecord]?
    var drafts:[FocusDraft]?
    func valid(for account:Account?)->Bool {
        guard owner==account?.owner else {return false}
        if let drafts {
            guard Set(drafts.map(\.id)).count==drafts.count,
                  drafts.allSatisfy({$0.program.valid && UUID(uuidString:$0.id) != nil &&
                      UUID(uuidString:$0.session) != nil && (account != nil ||
                         ($0.device=="local" && $0.program.space==AgendaStore.local))}) else {return false}
        }
        if let account {
            return local.isEmpty && Set(waiting.map(\.id)).count==waiting.count && waiting.allSatisfy { w in
                guard w.call.owner==account.owner,w.call.action=="focus" else {return false}
                if let p=w.projected {
                    return !w.call.command.kind.handoff && p.id==w.call.id && p.version==w.call.version+1 &&
                        p.device==w.device && p.program.valid
                }
                return w.call.command.kind.handoff
            }
        }
        return waiting.isEmpty && local.allSatisfy{$0.device=="local" && $0.program.space==AgendaStore.local}
    }
}

extension Notebook {
    var focus:FocusStore {
        get {focusStore ?? FocusStore(owner:account?.owner)}
        set {focusStore=newValue}
    }
    var focusDevice:String {account?.device ?? "local"}
    func focusTask(_ p:FocusProgram,zone:TimeZone = .current)->AgendaOccurrence? {
        guard let item=events.first(where:{$0.id==p.entry && $0.space==p.space})?.occurrence(p.index,in:zone),
              !item.value.private, p.note==nil || note(p.note)?.space==p.space else {return nil}
        return item
    }
    var heldFocus:PendingFocus? {
        focus.waiting.first{$0.device != focusDevice || $0.problem != nil}
    }
    var focusHistory:[FocusRecord] {
        guard focus.valid(for:account) else {return []}
        guard let account else {return focus.local}
        var values=account.library?.focus ?? []
        if heldFocus==nil {
            for pending in focus.waiting {
                guard let projection=pending.projected,focusTask(projection.program) != nil,
                      account.spaces.contains(where:{$0.id==projection.program.space}) else {continue}
                if values.contains(where:{$0.id==projection.id && ($0.finished || $0.version>projection.version || $0.device != projection.device)}) {continue}
                if !projection.finished,values.contains(where:{!$0.finished && $0.id != projection.id}) {continue}
                values.removeAll{$0.id==projection.id}
                values.insert(projection,at:0)
            }
        }
        return values
    }
    var timer:FocusRecord? {focusHistory.first{!$0.finished}}
    func blockedByTimer(in other:Notebook)->Bool {
        guard owner==other.owner,focusDevice==other.focusDevice,let active=other.timer else {return false}
        if let account {
            guard account.spaces.contains(where:{$0.id==active.program.space}) else {return false}
            // A closed scene may still have the last running snapshot of a
            // session that another device has since finished.
            if focusHistory.contains(where:{$0.id==active.id && $0.finished && $0.version>=active.version}) {
                return false
            }
        }
        return true
    }
    func focusTime(for state:FocusRecord,now:FocusAnchor = .now)->(at:Int64,uncertain:Bool) {
        guard focus.anchoredID==state.id,let anchor=focus.anchor,state.device==focusDevice else {return (now.wall,now.wall<state.since)}
        return anchor.reading(now)
    }
    mutating func anchorFocus(_ now:FocusAnchor = .now) {
        guard let current=timer,current.device==focusDevice,current.released != true else {
            if focusStore != nil {focus.anchoredID=nil;focus.anchor=nil}
            return
        }
        if focus.anchoredID != current.id {
            focus.anchoredID=current.id;focus.anchor=now
        }
    }
    mutating func observeDuration(_ session:FocusRecord) {
        guard session.finished,session.workTime>=60_000,learns(session.program.space),
              let event=focusTask(session.program),!event.value.private else {return}
        let duration=StudyDuration(space:session.program.space,entry:session.program.entry,
                                   at:session.since.asDate,minutes:Int((session.workTime+30_000)/60_000))
        var items=agenda.observations ?? []
        guard !items.contains(duration) else {return}
        items.append(duration)
        agenda.observations=Array(items.suffix(100))
    }

    @discardableResult
    mutating func controlFocus(_ control:FocusControl,now:FocusAnchor = .now)throws ->FocusCall {
        guard focus.valid(for:account) else {throw CarryIssue.wrongAccount}
        guard heldFocus==nil,!focus.waiting.contains(where:{$0.call.command.kind.handoff}) else {
            throw CarryIssue.service("focus","Check the waiting control before changing the timer.")
        }
        let current=timer
        if let p=control.program {
            guard current==nil,let target=focusTask(p),target.canFocus,target.version==p.entryVersion,
                  target.value.note==p.note else {throw CarryIssue.service("focus","Choose an open task, routine or study block.")}
        } else if current==nil {throw CarryIssue.unconfirmed}
        let time=current.map{focusTime(for:$0,now:now)} ?? (at:now.wall,uncertain:false)
        guard !time.uncertain || control.kind.handoff else {
            throw CarryIssue.service("clock","Check the change in device time before continuing.")
        }
        let call=FocusCall(owner:owner,id:current?.id ?? newID(),version:current?.version ?? 0,at:time.at,command:control)
        if control.kind.handoff {
            guard let account,focus.waiting.isEmpty,let current else {throw CarryIssue.unconfirmed}
            switch control.kind {
            case .offer:
                guard current.device==account.device,current.offer==nil,control.to != account.device,
                      account.devices.contains(where:{$0.id==control.to && ["iPad","iPhone"].contains($0.label)}) else {throw CarryIssue.unconfirmed}
            case .accept,.decline:guard current.offer?.to==account.device,current.offer!.until>now.wall else {throw CarryIssue.unconfirmed}
            case .recover:guard current.released==true else {throw CarryIssue.unconfirmed}
            case .cancel:guard current.device==account.device,current.offer != nil else {throw CarryIssue.unconfirmed}
            default:throw CarryIssue.unconfirmed
            }
            focus.waiting.append(PendingFocus(device:account.device,call:call,projected:nil))
        } else {
            var projected=try call.applying(current,device:focusDevice)
            if control.kind == .start,let item=focusTask(projected.program) {
                projected.source=focusSource(item)
            }
            if let current,let writing=editingFocus(current),
               writing.progress==control.progress,writing.next==control.next {
                focus.drafts?.removeAll{$0.id==writing.id}
            }
            if account==nil {
                focus.local.removeAll{$0.id==call.id}
                focus.local.insert(projected,at:0)
                focus.local=Array(focus.local.prefix(40))
                observeDuration(projected)
            } else {
                focus.waiting.append(PendingFocus(device:focusDevice,call:call,projected:projected,
                                                  original:focusTask(projected.program)?.original))
            }
        }
        focus.notice=nil
        anchorFocus(now)
        return call
    }

    mutating func acceptFocus(_ pending:PendingFocus,reply:Reply)throws {
        guard let account,let data=reply.data,data.owner==owner,data.device==account.device,
              focus.waiting.first==pending,pending.device==account.device,pending.call.owner==owner,
              let receipt=reply.receipt,receipt.operation==pending.id,receipt.focus==pending.call.id,
              let version=receipt.focusVersion,version>=pending.call.version+1,
              pending.projected==nil || receipt.space==pending.projected?.program.space,
              let confirmed=data.library?.focus?.first(where:{$0.id==receipt.focus && $0.program.space==receipt.space}),
              pending.projected==nil || pending.projected?.program.matches(confirmed.program)==true,
              confirmed.version>=version,receipt.ignored != true || confirmed.finished else {throw CarryIssue.unconfirmed}
        try accept(data)
        focus.waiting.removeFirst()
        if receipt.ignored==true {
            keepLateFocusNote(pending,confirmed:confirmed)
            focus.notice=focus.drafts?.contains(where:{$0.id==pending.id})==true
                ? String(localized:"This timer already ended. Your words are in On-device checkpoints.")
                : "This session already ended. The later action is in its history."
        } else if pending.call.command.kind == .finish {observeDuration(confirmed)}
        anchorFocus()
    }

    mutating func keepFocusCopy() {
        guard let held=heldFocus else {return}
        let related=focus.waiting.filter{$0.call.id==held.call.id}
        if let record=related.compactMap(\.projected).last {
            focus.carried=Array(([record]+(focus.carried ?? [])).prefix(40))
        }
        focus.waiting.removeAll{$0.call.id==held.call.id}
        anchorFocus()
    }
}
