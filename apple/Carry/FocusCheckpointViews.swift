import SwiftUI

struct FocusCheckpoints:View {
    @Bindable var desk:Desk
    let item:FocusRecord
    var body:some View {
        if let items=item.checkpoints,!items.isEmpty,desk.book.focusTask(item.program) != nil {
            Section {
                ForEach(items.reversed()){point in
                    VStack(alignment:.leading,spacing:6) {
                        HStack {
                            Text(point.phase.title).font(.subheadline.weight(.medium))
                            Text(FocusRecord.duration(point.elapsed)).monospacedDigit()
                        }
                        .font(.subheadline)
                        Text(point.at.asDate,format:.dateTime.month().day().hour().minute().second())
                            .font(.footnote).foregroundStyle(.secondary)
                        if !point.progress.isEmpty {Text(point.progress).textSelection(.enabled)}
                        if !point.next.isEmpty {LabeledContent("Next",value:point.next).textSelection(.enabled)}
                        if desk.book.focus.waiting.contains(where:{$0.id==point.id}) {
                            Label("Waiting to sync",systemImage:"clock").font(.caption)
                        }
                    }
                }
            } header:{Text("Recent checkpoints")} footer:{
                Text("Up to 40 checkpoints per session. Saving one leaves the timer unchanged.")
            }
        }
    }
}

struct SavedFocusDraft:View {
    @Bindable var desk:Desk
    let id:String
    @Environment(\.dismiss) private var dismiss
    @State private var proposal:FocusNextStep?
    @State private var remove:FocusDraft?
    @State private var changed=false
    private var draft:FocusDraft? {
        guard !desk.locked,desk.session?.expired != true else {return nil}
        return desk.book.separateFocusNotes.first{$0.id==id}
    }
    var body:some View {
        Form {
            if let draft {
                Section {
                    Text(draft.program.goal).font(.headline)
                    Text(draft.at.asDate,format:.dateTime.month().day().hour().minute().second())
                    if draft.late {
                        Text("This arrived after the session ended. The confirmed time and final checkpoint are unchanged.")
                    } else {
                        Text("These words were still on this device when the timer changed.")
                    }
                    if !draft.progress.isEmpty {Text(draft.progress).textSelection(.enabled)}
                    if !draft.next.isEmpty {LabeledContent("Next",value:draft.next).textSelection(.enabled)}
                }
                if let confirmed=desk.book.focusHistory.first(where:{$0.id==draft.session && $0.program==draft.program}) {
                    Section("Current session record") {
                        if !confirmed.progress.isEmpty {Text(confirmed.progress)}
                        if !confirmed.next.isEmpty {LabeledContent("Next",value:confirmed.next)}
                        if confirmed.finished {LabeledContent("Focused",value:FocusRecord.duration(confirmed.workTime))}
                    }
                }
                if let match=desk.book.nextStepProposal(draft) {
                    Section {
                        Button("Use as task’s next step"){proposal=match}
                            .disabled(desk.busy || !desk.stored)
                    } footer:{Text("Review the change before saving. The task will stay open.")}
                } else if let task=desk.book.taskForFocusDraft(draft),!draft.next.isEmpty,task.progress?.next==draft.next {
                    if desk.book.agenda.queue.contains(where:{$0.projected.id==task.entry}) {
                        Label("Waiting to sync",systemImage:"clock")
                    } else {Label("Already on this task",systemImage:"checkmark")}
                }
                Button("Remove from this device",role:.destructive){remove=draft}.disabled(desk.busy || !desk.stored)
            } else {
                ContentUnavailableView("Checkpoint unavailable",systemImage:"doc.questionmark")
            }
        }
        .navigationTitle("On-device checkpoint")
        .alert("Use as task’s next step?",isPresented:Binding(get:{proposal != nil},set:{if !$0 {proposal=nil}}),presenting:proposal){item in
            Button("Cancel",role:.cancel){}
            Button("Save next step"){if !desk.keepNextStep(item) {changed=true}}
        } message:{item in
            let before=item.task.progress?.next ?? ""
            Text(item.task.value.title+"\n"+(before.isEmpty ? "":before+" → ")+item.draft.next)
        }
        .confirmationDialog("Remove this checkpoint from the device?",isPresented:Binding(get:{remove != nil},set:{if !$0 {remove=nil}}),titleVisibility:.visible,presenting:remove){item in
            Button("Remove",role:.destructive){
                guard item==draft,!desk.busy,desk.changeBook({$0.focus.drafts?.removeAll{$0.id==item.id}}) else {
                    changed=true
                    return
                }
                dismiss()
            }
        } message:{_ in Text("The shared session and task won’t change.")}
        .alert("The task changed. Review it again.",isPresented:$changed){Button("OK",role:.cancel){}}
    }
}
