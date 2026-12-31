import Foundation

// Unsent writing belongs to a single device and task. The confirmed clock
// can change hands independently, including while this device is offline.
struct FocusDraft:Codable,Equatable,Identifiable {
    let id:String
    let session,device:String
    let program:FocusProgram
    let original:AgendaStamp
    let late:Bool
    let priorProgress,priorNext:String
    var progress,next:String
    var at:Int64
}

struct FocusNextStep:Identifiable,Equatable {
    let owner,device:String
    let draft:FocusDraft
    let task:AgendaOccurrence
    var id:String {draft.id}
}

extension FocusProgram {
    // The service trims the goal when creating a timer.
    func matches(_ confirmed:FocusProgram)->Bool {
        var sent=self
        sent.goal=goal.trimmingCharacters(in:.whitespacesAndNewlines)
        return self==confirmed || sent==confirmed
    }
}

extension Notebook {
    func taskForFocusDraft(_ draft:FocusDraft)->AgendaOccurrence? {
        let p=draft.program
        guard focus.valid(for:account),
              account==nil || account?.spaces.contains(where:{$0.id==p.space})==true,
              let task=focusTask(p),task.original==draft.original,task.value.note==p.note else {return nil}
        return task
    }
    func editingFocus(_ record:FocusRecord)->FocusDraft? {
        guard !record.finished,record.device==focusDevice,record.released != true else {return nil}
        return focus.drafts?.first{note in
            !note.late && note.device==focusDevice && note.session==record.id &&
            note.program==record.program && note.priorProgress==record.progress &&
            note.priorNext==record.next && taskForFocusDraft(note) != nil
        }
    }
    var separateFocusNotes:[FocusDraft] {
        let editing=timer.flatMap(editingFocus)?.id
        return (focus.drafts ?? []).filter{$0.id != editing && taskForFocusDraft($0) != nil}
    }

    @discardableResult
    mutating func writeFocusDraft(_ record:FocusRecord,progress:String?=nil,next:String?=nil,at:Int64=Date().alertMS)->Bool {
        guard timer==record,record.device==focusDevice,record.released != true,
              heldFocus==nil,!focus.waiting.contains(where:{$0.call.command.kind.handoff}),
              let task=focusTask(record.program),task.value.note==record.program.note else {return false}
        let existing=editingFocus(record)
        var draft=existing ?? FocusDraft(id:newID(),session:record.id,device:focusDevice,program:record.program,
            original:task.original,late:false,priorProgress:record.progress,priorNext:record.next,
            progress:record.progress,next:record.next,at:at)
        if let progress {draft.progress=progress}
        if let next {draft.next=next}
        if draft==existing {return false}
        draft.at=at
        focus.drafts?.removeAll{$0.id==draft.id}
        if draft.progress != record.progress || draft.next != record.next {
            focus.drafts=[draft]+(focus.drafts ?? [])
        }
        return true
    }

    // The service only acknowledges the late control in its timeline.
    // Keep the user's words here without modifying the finished interval.
    mutating func keepLateFocusNote(_ pending:PendingFocus,confirmed:FocusRecord) {
        let call=pending.call
        guard [.checkpoint,.advance,.finish].contains(call.command.kind),
              let progress=call.command.progress,let next=call.command.next,
              !progress.isEmpty || !next.isEmpty,
              call.id==confirmed.id,call.owner==owner,confirmed.finished,
              let projected=pending.projected,projected.program.matches(confirmed.program),
              let original=pending.original ?? focusTask(confirmed.program)?.original,
              focus.drafts?.contains(where:{$0.id==call.operation}) != true else {return}
        let draft=FocusDraft(id:call.operation,session:confirmed.id,device:pending.device,program:confirmed.program,
            original:original,late:true,priorProgress:confirmed.progress,priorNext:confirmed.next,
            progress:progress,next:next,at:call.at)
        focus.drafts=[draft]+(focus.drafts ?? [])
    }

    func nextStepProposal(_ draft:FocusDraft)->FocusNextStep? {
        guard separateFocusNotes.contains(draft),let task=taskForFocusDraft(draft),task.canFocus,
              !draft.next.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty,draft.next.utf16.count<=500,
              task.progress?.next != draft.next else {return nil}
        return FocusNextStep(owner:owner,device:focusDevice,draft:draft,task:task)
    }
}
