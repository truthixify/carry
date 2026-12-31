import SwiftUI

extension AgendaValue {
    func reminderOffset(_ lead:Int)->String {
        let point=due==nil ? "start":"deadline"
        if lead==0 {return "At "+point}
        return "\(lead) "+(lead==1 ? "minute":"minutes")+" before "+point
    }
    var reminderOffsets:[String] {
        Set(reminders).sorted(by:>).map(reminderOffset)
    }
}

struct AgendaEditor:View {
    @Bindable var desk:Desk
    @State var draft:AgendaDraft
    let zone:TimeZone
    var onSave:((AgendaStamp,String)->Void)?
    @Environment(\.dismiss) private var dismiss
    @State private var trouble=""
    @State private var confirm=false
    @State private var next=""
    @State private var split=false
    @State private var firstPart=15
    @State private var continuation=Date()
    @FocusState private var typing:Bool
    private var v:AgendaValue {draft.value}
    private var space:Space? {desk.account?.spaces.first{$0.id==draft.space}}
    private var peers:[ProjectTask] {
        (space?.details.tasks ?? []).filter{$0.id != draft.command.id}
    }
    private var stale:Bool {
        if let series=draft.series {return desk.book.events.first{$0.id==series.id} != series}
        if let existing=draft.existing {
            return space?.details.tasks.first(where:{$0.id==existing.id})?.fields != existing.fields
        }
        return desk.account != nil && space==nil
    }
    private var changes:[AgendaCommand] {
        if !split {return [draft.command]}
        return draft.splitCommand(after:firstPart,resume:continuation) ?? []
    }
    var body:some View {
        Form {
            if !trouble.isEmpty {
                Section {Label(trouble,systemImage:"exclamationmark.circle").foregroundStyle(.red)}
            }
            identity
            Section("Planned time") {
                AgendaTimeField(label:"Starts",stamp:$draft.value.start,display:zone)
                if v.start.minute != nil {AgendaMinutes(title:"Duration",value:$draft.value.minutes)}
                Toggle("Pin this time",isOn:$draft.value.fixed)
            }
            if draft.editableRepeat {
                Section("Repeat") {
                    Toggle("Repeat",isOn:Binding(get:{v.rule != nil},set:{draft.value.rule=$0 ? AgendaRule():nil}))
                    if let rule=Binding($draft.value.rule) {
                        AgendaRepeatField(rule:rule,anchor:$draft.value.start)
                    }
                }
            }
            if !v.private {work}
            if v.kind != .busy {reminders}
            summary
            if let item=draft.selected {progress(item)}
        }
        .scrollDismissesKeyboard(.interactively)
        .navigationTitle(draft.title).navigationBarTitleDisplayMode(.inline)
        .scrollContentBackground(.hidden).background(Color.shelf)
        .toolbar {
            ToolbarItem(placement:.cancellationAction){Button("Cancel"){dismiss()}}
            ToolbarItem(placement:.confirmationAction) {
                Button("Save") {
                    typing=false
                    if let issue=validation {trouble=issue}
                    else if needsConfirmation {confirm=true}
                    else {save()}
                }.disabled(!desk.stored || desk.locked).keyboardShortcut(.defaultAction)
            }
            ToolbarItemGroup(placement:.keyboard) {
                Spacer()
                Button("Done"){UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder),to:nil,from:nil,for:nil)}
            }
        }
        .alert("Review calendar changes",isPresented:$confirm) {
            Button("Keep editing",role:.cancel){}
            Button("Save changes"){save()}
        } message:{Text(preview)}
        .alert("Check this entry",isPresented:Binding(get:{!trouble.isEmpty},set:{if !$0 {trouble=""}})){
            Button("OK",role:.cancel){}
        } message:{Text(trouble)}
    }

    @ViewBuilder private var identity:some View {
        Section {
            if let account=desk.account {
                if draft.canChangeProject {
                    Picker("Project",selection:$draft.space) {
                        ForEach(account.spaces){s in Text(s.display(in:account.spaces)).tag(s.id)}
                    }.onChange(of:draft.space) {
                        draft.value.note=nil;draft.value.parent=nil;draft.value.task=nil;draft.value.needs=[]
                    }
                } else {LabeledContent("Project",value:space?.title ?? "Unavailable")}
            }
            if draft.series==nil && draft.existing==nil {
                Picker("Type",selection:$draft.value.kind) {
                    ForEach(AgendaKind.allCases,id:\.self){kind in Label(kind.name,systemImage:kind.symbol).tag(kind)}
                }.onChange(of:v.kind){_,kind in
                    draft.value.fixed=kind.usuallyFixed
                    draft.value.private=kind == .busy
                    draft.value.parent=nil;draft.value.needs=[];draft.value.task=nil
                    if kind == .busy {
                        draft.value.note=nil;draft.value.due=nil;draft.value.available=nil
                        draft.value.goal="";draft.value.reminders=[]
                    }
                }
            } else {Label(v.kind.name,systemImage:v.kind.symbol)}
            TextField("Title",text:$draft.value.title,axis:.vertical).focused($typing).accessibilityIdentifier("Calendar title")
            if !v.private {
                TextField("Goal",text:$draft.value.goal,axis:.vertical).focused($typing)
            } else {
                Label("Only you can see this title. Shared time shows as busy.",systemImage:"lock")
                    .font(.footnote).foregroundStyle(.secondary)
            }
            if let source=v.source {LabeledContent("Source",value:source.calendar)}
            if let series=draft.series,series.repeating {
                Text(scopeExplanation).font(.footnote).foregroundStyle(.secondary)
            }
        }
    }
    private var scopeExplanation:String {
        switch draft.scope {
        case .once:return "Only the selected date changes. Other dates keep their times."
        case .future:return "Replace this date and the timetable after it. Earlier completions and later individual exceptions stay recorded."
        case .series:return "Replace the timetable from its first date. Individual exceptions and completion history stay recorded."
        }
    }
    @ViewBuilder private var work:some View {
        Section("Planning") {
            Picker("Priority",selection:$draft.value.priority) {
                Text("Low").tag(0);Text("Normal").tag(1);Text("High").tag(2)
            }
            AgendaMinutes(title:"Estimate",value:$draft.value.estimate,maximum:40320)
            if !v.fixed && v.start.minute != nil {
                Toggle("Allow shorter blocks",isOn:$draft.value.split)
                if draft.series?.repeating==false && v.minutes>1 && draft.selected?.state == .open {
                    Toggle("Split into two blocks",isOn:$split).onChange(of:split) {
                        firstPart=max(1,v.minutes/2)
                        continuation=(v.start.instant() ?? Date()).addingTimeInterval(TimeInterval(v.minutes*60+900))
                    }
                    if split {
                        Stepper("First block · \(firstPart) min",value:$firstPart,in:1...max(1,v.minutes-1))
                        DatePicker("Resume",selection:$continuation).environment(\.timeZone,v.start.timeZone ?? zone)
                        Text("Create a separate \(max(0,v.minutes-firstPart))-minute block. The deadline stays the same.").font(.footnote)
                    }
                }
            }
            Toggle("Set earliest start",isOn:Binding(get:{v.available != nil},set:{draft.value.available=$0 ? v.start:nil}))
            if let available=Binding($draft.value.available) {AgendaTimeField(label:"Available",stamp:available,display:zone)}
        }
        Section("Deadline") {
            if let suggestion=draft.suggestedDeadline,v.due==nil || draft.usingSuggestedDate {
                Text("Suggested in the brief · \(suggestion.day)").font(.headline)
                Text(suggestion.zone).font(.caption).foregroundStyle(.secondary)
                Toggle("Use suggested date",isOn:Binding(get:{draft.usingSuggestedDate},set:{draft.chooseSuggestedDate($0)}))
                if let source=draft.deadlineSource ?? draft.confirmedSource {
                    NavigationLink("Check original passage"){PassageScreen(desk:desk,space:draft.space,source:source)}
                }
            }
            if !draft.usingSuggestedDate {
                Toggle("Set hard deadline",isOn:Binding(get:{v.due != nil},set:{draft.value.due=$0 ? v.start.shifted(days:1):nil}))
            }
            if !draft.usingSuggestedDate,let due=Binding($draft.value.due) {
                AgendaTimeField(label:"Due",stamp:due,display:zone)
                if let task=draft.existing ?? space?.details.tasks.first(where:{$0.id==draft.command.id}),let source=task.source {
                    NavigationLink("Check original passage"){PassageScreen(desk:desk,space:draft.space,source:source)}
                }
                Text("Moving the planned start leaves this deadline in place.").font(.footnote).foregroundStyle(.secondary)
            }
        }
        if let account=desk.account {
            Section("Project links") {
                Picker("Note",selection:$draft.value.note) {
                    Text("None").tag(nil as String?)
                    ForEach(account.notes.filter{$0.space==draft.space}){n in Text(n.title.noteTitle).tag(n.id as String?)}
                }
                if !peers.isEmpty {
                    if v.kind == .task {
                        Picker("Parent task",selection:$draft.value.parent) {
                            Text("None").tag(nil as String?)
                            ForEach(peers.filter{!v.needs.contains($0.id)}) {t in Text(t.title).tag(t.id as String?)}
                        }
                    } else {
                        Picker("Task",selection:$draft.value.task) {
                            Text("None").tag(nil as String?)
                            ForEach(peers){t in Text(t.title).tag(t.id as String?)}
                        }
                    }
                    NavigationLink("Dependencies · \(v.needs.count)") {
                        List(peers.filter{$0.id != v.parent}){task in
                            Toggle(task.title,isOn:Binding(get:{draft.value.needs.contains(task.id)},set:{on in
                                draft.value.needs.removeAll{$0==task.id}
                                if on {draft.value.needs.append(task.id)}
                            }))
                        }.navigationTitle("Finish these first")
                    }
                }
            }
        }
    }
    private var reminders:some View {
        Section {
            NavigationLink("Reminders · \(v.reminders.count)") {
                List([0,5,10,15,30,60,120,1440],id:\.self){lead in
                    let label=lead==0 ? "At start":(lead==1440 ? "A day before":"\(lead) minutes before")
                    Toggle(label,isOn:Binding(get:{draft.value.reminders.contains(lead)},set:{on in
                        draft.value.reminders.removeAll{$0==lead}
                        if on {draft.value.reminders.append(lead)}
                    }))
                }.navigationTitle("Reminder times")
            }
        } footer:{Text("Leads count back from the deadline when there is one. Open Notifications to enable alerts and check delivery on this device.")}
    }
    private var validation:String? {
        if stale {return "This entry changed elsewhere. Reopen it before editing. Your form is still here."}
        if let issue=v.problem {return issue}
        if changes.isEmpty {return "Choose a second start after the first block ends."}
        return nil
    }
    private var warnings:[String] {
        var reasons:[String]=[]
        for command in changes {
            guard let value=command.value,let start=value.start.instant(displayDayIn:zone) else {continue}
            let end=value.end(from:start,in:zone)
            if let deadline=value.due?.instant(deadline:true),end>deadline {reasons.append("This runs past the deadline.")}
            if let earliest=value.available?.instant(),start<earliest {reasons.append("This starts before you’re available.")}
            if command.wouldOverlap(in:desk.book,zone:zone,originalEntry:draft.command.id) {
                reasons.append("Another commitment overlaps this time.")
            }
        }
        return reasons
    }
    private var needsConfirmation:Bool {draft.series != nil || draft.usingSuggestedDate || split || !warnings.isEmpty}
    private var preview:String {
        var lines=[v.title,v.start.display(in:zone)+" · "+zone.identifier]
        if v.start.minute != nil {lines.append("\(v.minutes) minutes")}
        if let due=v.due {lines.append("Due "+due.display(in:zone))}
        for offset in v.reminderOffsets {lines.append("Reminder · "+offset)}
        if draft.series?.repeating==true {lines.append(scopeExplanation)}
        if draft.selected?.value.fixed==true {lines.append("You’re changing a pinned commitment.")}
        if split {lines.append("This creates a second block.")}
        return (lines+warnings).joined(separator:"\n")
    }
    private var summary:some View {
        Section("Review") {Text(preview).font(.callout)}
    }
    private func save() {
        if let issue=validation {trouble=issue;return}
        if desk.scheduleEntries(changes) {onSave?(v.start,draft.space);dismiss()}
        else {trouble=desk.message.isEmpty ? "Couldn’t save the entry on this device.":desk.message}
    }
    @ViewBuilder private func progress(_ item:AgendaOccurrence)->some View {
        Section("Progress on "+item.original.day) {
            TextField("Next step",text:$next,axis:.vertical)
            ForEach(AgendaState.allCases.filter{$0 != item.state},id:\.self){state in
                Button(state.action) {
                    if desk.scheduleEntries([.mark(state,item,next:next)]) {dismiss()}
                    else {trouble=desk.message}
                }
            }
            if let history=draft.series?.history {
                ForEach(history.indices.reversed(),id:\.self){index in
                    let change=history[index]
                    VStack(alignment:.leading) {
                        Text(change.status.rawValue.capitalized+" · "+change.original.day)
                        Text(change.at.asDate.formatted()).font(.caption).foregroundStyle(.secondary)
                        if !change.next.isEmpty {Text(change.next)}
                    }
                }
            }
        }
    }
}

extension AgendaState {
    var action:String {
        switch self {
        case .open:return "Reopen"
        case .skipped:return "Skip this date"
        case .cancelled:return "Cancel this date"
        case .done:return "Mark complete"
        }
    }
}
