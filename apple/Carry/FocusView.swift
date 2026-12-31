import SwiftUI

struct FocusStrip:View {
    @Bindable var desk:Desk
    let timer:FocusRecord
    var body:some View {
        TimelineView(.periodic(from:.now,by:1)){_ in
            let time=desk.book.focusTime(for:timer)
            let ended=timer.ended(at:time.at)
            HStack {
                Button {desk.showFocus()} label:{
                    HStack {
                        Image(systemName:ended ? "flag.checkered":"timer").font(.title2)
                        VStack(alignment:.leading) {
                            Text(ended ? "Interval ended":timer.phase.title).font(.headline)
                            Text(timer.program.goal).lineLimit(1).foregroundStyle(.secondary)
                        }
                        Spacer()
                        Text(timer.time(at:time.at)).monospacedDigit()
                    }.frame(maxWidth:.infinity,alignment:.leading)
                }.buttonStyle(.plain)
                if !time.uncertain,!ended,timer.device==desk.book.focusDevice,timer.released != true {
                    Button(timer.paused ? "Resume":"Pause",systemImage:timer.paused ? "play.fill":"pause.fill"){
                        desk.focusControl(.init(kind:timer.paused ? .resume:.pause))
                    }.labelStyle(.iconOnly).frame(minWidth:44,minHeight:44)
                }
            }.padding(.leading,16).padding(.trailing,10).padding(.vertical,12)
                .background(Color.paper,in:RoundedRectangle(cornerRadius:18))
        }
    }
}

enum FocusField:Hashable {case goal,progress,next}

struct FocusView:View {
    @FocusState private var field:FocusField?
    @Environment(\.openWindow) private var open
    @Environment(\.supportsMultipleWindows) private var multipleWindows
    @Bindable var desk:Desk
    @State private var selected=""
    @State private var mode=FocusProgram.Mode.pomodoro
    @State private var work=25
    @State private var short=5
    @State private var long=15
    @State private var cycles=4
    @State private var goal=""
    var body:some View {
        let items=desk.book.timer==nil ? choices:[]
        let task=items.first(where:{$0.id==selected}) ?? items.first
        Form {
            if !desk.message.isEmpty || !desk.stored {Notice(desk:desk)}
            if let slot=desk.timerWindow {
                if multipleWindows {
                    Button("Open timer window",systemImage:"macwindow") {
                        if desk.canOpenTimer(slot) {open(value:slot)}
                    }
                } else {
                    Text("Enable windowed apps on iPad to open another window.")
                }
            }
            if let held=desk.book.heldFocus {
                Section("Review timer") {
                    Text(held.problem ?? "The waiting action belongs to an earlier sign-in on this device.")
                    if let last=desk.book.focus.waiting.last(where:{$0.call.id==held.call.id})?.projected,
                       desk.book.focusTask(last.program) != nil {
                        Text("Saved here · \(last.phase.title) · \(last.time(at:held.call.at))")
                        if !last.progress.isEmpty {Text(last.progress)}
                        if !last.next.isEmpty {Text(last.next)}
                    }
                    Button(held.projected==nil ? "Use the confirmed timer":"Keep local history and use the confirmed timer"){
                        desk.changeBook{$0.keepFocusCopy()}
                    }.disabled(desk.busy)
                }
            } else if !desk.book.focus.waiting.isEmpty {
                Section {
                    if desk.book.focus.waiting.contains(where:{$0.call.command.kind.handoff}) {
                        Label("Waiting for transfer confirmation. The original device is still responsible.",systemImage:"arrow.triangle.2.circlepath")
                    } else {
                        Label("Saved on this device. Waiting to sync.",systemImage:"clock")
                    }
                    if !desk.busy {Button("Sync now"){Task {await desk.refresh()}}}
                }
            }
            if let notice=desk.book.focus.notice {Text(notice).font(.callout)}
            let drafts=desk.book.separateFocusNotes
            if !drafts.isEmpty {
                Section("On-device checkpoints") {
                    ForEach(drafts){draft in
                        NavigationLink {SavedFocusDraft(desk:desk,id:draft.id)} label:{
                            VStack(alignment:.leading,spacing:4) {
                                Text(draft.program.goal)
                                Text(draft.at.asDate,format:.dateTime.month().day().hour().minute())
                                    .font(.caption).foregroundStyle(.secondary)
                            }
                        }
                    }
                }
            }
            if let timer=desk.book.timer {
                RunningFocus(desk:desk,timer:timer,field:$field).id(timer.id)
            } else {
                setup(items,task:task).disabled(desk.book.heldFocus != nil)
            }
            let completed=desk.book.focusHistory.filter(\.finished)
            if !completed.isEmpty {
                Section("Recent sessions") {
                    ForEach(completed){item in
                        NavigationLink {FocusHistory(desk:desk,item:item,archived:false)} label:{
                            VStack(alignment:.leading) {
                                Text(item.program.goal)
                                Text("\(item.started.asDate.formatted(date:.abbreviated,time:.shortened)) · \(FocusRecord.duration(item.workTime)) focused")
                                    .font(.footnote).foregroundStyle(.secondary)
                                if !item.next.isEmpty {Text(item.next).font(.callout).lineLimit(2)}
                            }
                        }
                    }
                }
            }
            let copies=(desk.book.focus.carried ?? []).filter{desk.book.focusTask($0.program) != nil}
            if !copies.isEmpty {
                Section("Local copies") {
                    ForEach(copies.indices,id:\.self){index in
                        NavigationLink(copies[index].program.goal){FocusHistory(desk:desk,item:copies[index],archived:true)}
                    }
                }
            }
        }
        .scrollDismissesKeyboard(.interactively)
        .toolbar {
            ToolbarItemGroup(placement:.keyboard) {
                if field == .progress {
                    Button("Next"){field = .next}.accessibilityIdentifier("focus.nextField")
                }
                Spacer()
                Button("Done"){field=nil}.accessibilityIdentifier("focus.done")
            }
        }
        .onChange(of:desk.book.timer?.id){field=nil}
        // Keep the confirmation and its keyboard shortcut outside lazy form
        // rows, including when a narrow window shows only the first fields.
        .safeAreaInset(edge:.bottom) {
            if let task,desk.book.timer==nil {
                let start=request(task)
                Button {start.start()} label:{Label("Start focus",systemImage:"play.fill").frame(maxWidth:.infinity)}
                    .buttonStyle(.borderedProminent).controlSize(.large)
                    .keyboardShortcut(WorkspaceKey.start.binding)
                    .disabled(!start.available)
                    .padding(.horizontal).padding(.vertical,8).background(.bar)
            }
        }
    }
}

struct StartFocusRequest {
    let desk:Desk
    let owner,device:String
    let program:FocusProgram
    let validGoal:Bool

    @MainActor var available:Bool {
        guard validGoal,desk.panel == .focus,!desk.busy,desk.stored,!desk.locked,!desk.signingInHere,
              desk.session?.expired != true,desk.book.owner==owner,desk.book.focusDevice==device,
              desk.book.timer==nil,desk.book.heldFocus==nil,
              let current=desk.book.focusTask(program) else {return false}
        return current.canFocus && current.version==program.entryVersion && current.value.note==program.note
    }

    @MainActor func start() {
        guard available else {return}
        desk.focusControl(.init(kind:.start,program:program))
    }
}

extension FocusView {
    private var choices:[AgendaOccurrence] {
        let now=Date()
        let span=DateInterval(start:now.addingTimeInterval(-7*86400),end:now.addingTimeInterval(30*86400))
        var options=desk.book.events.flatMap { series -> [AgendaOccurrence] in
            if !series.repeating {return [series.occurrence(0,in:.current)].compactMap{$0}}
            return series.occurrences(in:span,zone:.current)
        }.filter(\.canFocus).sorted{abs($0.when.timeIntervalSince(now))<abs($1.when.timeIntervalSince(now))}
        if let pick=desk.focusSelection,let exact=desk.book.focusTask(pick.focusProgram),exact.canFocus {
            options.removeAll{$0.id==exact.id}
            options.insert(exact,at:0)
        }
        return options
    }
    private func request(_ task:AgendaOccurrence)->StartFocusRequest {
        var program=task.focusProgram
        program.mode=mode
        program.work=mode == .open ? 0:mode == .pomodoro ? 25:work
        program.short=short;program.long=long;program.cycles=cycles
        let outcome=goal.trimmingCharacters(in:.whitespacesAndNewlines)
        if !outcome.isEmpty {program.goal=outcome}
        return StartFocusRequest(desk:desk,owner:desk.book.owner,device:desk.book.focusDevice,program:program,
                                 validGoal:goal.utf16.count<=500)
    }

    @ViewBuilder private func setup(_ items:[AgendaOccurrence],task:AgendaOccurrence?)->some View {
        if let task {
            Section("Work on") {
                Menu {
                    Picker("Task",selection:Binding(get:{task.id},set:{selected=$0;goal=""})) {
                        ForEach(items){item in
                            Text("\(item.value.title) · \(item.when.formatted(date:.abbreviated,time:.shortened))").tag(item.id)
                        }
                    }.pickerStyle(.inline)
                } label:{
                    HStack(spacing:12) {
                        VStack(alignment:.leading,spacing:5) {
                            Text(verbatim:task.value.title)
                                .font(.headline).foregroundStyle(.primary)
                                .multilineTextAlignment(.leading).lineLimit(nil).fixedSize(horizontal:false,vertical:true)
                            if let project=desk.account?.spaces.first(where:{$0.id==task.space}) {
                                Text(project.title).font(.subheadline).foregroundStyle(.secondary)
                            }
                        }
                        Spacer(minLength:0)
                        Image(systemName:"chevron.up.chevron.down").font(.footnote)
                    }
                }
                .accessibilityIdentifier("focus.task")
                .accessibilityLabel("Task")
                .accessibilityValue(Text(verbatim:task.value.title+" · "+task.when.formatted(date:.abbreviated,time:.shortened)))
                LabeledContent("Start",value:task.when.formatted(date:.abbreviated,time:.shortened))
                if let due=task.value.due {
                    LabeledContent("Due",value:due.display(in:.current))
                        .accessibilityIdentifier("focus.deadline")
                }
                TextField(task.focusProgram.goal,text:$goal,axis:.vertical)
                    .focused($field,equals:.goal)
                    .accessibilityLabel("What should change by the end?")
                if let note=desk.book.note(task.value.note),note.space==task.space {Label(note.title,systemImage:"doc.text")}
                FocusPassage(desk:desk,space:task.space,source:desk.book.focusSource(task))
            }
            Section {
                Picker("Timer",selection:$mode) {
                    ForEach(FocusProgram.Mode.allCases,id:\.self){m in Text(m.title).tag(m)}
                }
                if (1...720).contains(task.value.minutes),mode != .custom || work != task.value.minutes {
                    Button("Use scheduled time · \(task.value.minutes) min") {
                        work=task.value.minutes;mode = .custom
                    }
                }
                if mode == .custom {Stepper("Work · \(work) min",value:$work,in:1...720)}
                else if mode == .pomodoro {Text("25 minutes of focus").foregroundStyle(.secondary)}
                DisclosureGroup("Breaks") {
                    Stepper("Short · \(short) min",value:$short,in:1...120)
                    Stepper("Long · \(long) min",value:$long,in:1...240)
                    Stepper("Long break every \(cycles) blocks",value:$cycles,in:1...12)
                }
            } footer:{
                Text(desk.account==nil ? "Saved on this device. You decide when to mark the task complete.":"Carry keeps one active timer. You can hand it off to another signed-in device.")
            }
        } else {
            Section {
                ContentUnavailableView("Choose work to focus on",systemImage:"timer",description:Text("Add an open task, study block or routine. You can also start from a date in Calendar."))
                Button("Open calendar"){desk.panel = .calendar}
            }
        }
    }
}

struct FocusHistory:View {
    @Bindable var desk:Desk
    let item:FocusRecord
    let archived:Bool
    var body:some View {
        Form {
            Section(item.program.goal) {
                if archived {Text("A local copy of an interrupted change. This timer is no longer running here.")}
                LabeledContent("Focused",value:FocusRecord.duration(item.workTime))
                LabeledContent("Breaks",value:FocusRecord.duration(item.restTime))
                if !item.progress.isEmpty {Text(item.progress)}
                if !item.next.isEmpty {LabeledContent("Next",value:item.next)}
                if let task=desk.book.focusTask(item.program) {
                    FocusPassage(desk:desk,space:task.space,source:item.source)
                    if let note=task.value.note,desk.book.note(note)?.space==task.space {
                        Button("Open linked note"){desk.select(note);desk.panel=nil}
                    }
                    if !archived,task.state == .open {
                        Button("Mark \(task.value.title) complete"){desk.scheduleEntries([.mark(.done,task,next:item.next)])}
                    } else if task.state == .done {Label("Task complete",systemImage:"checkmark.circle")}
                }
            }
            FocusCheckpoints(desk:desk,item:item)
            Section("Intervals") {
                ForEach(item.intervals.indices,id:\.self){i in
                    let turn=item.intervals[i]
                    VStack(alignment:.leading) {
                        LabeledContent(turn.phase.title,value:FocusRecord.duration(turn.elapsed))
                        if !turn.progress.isEmpty {Text(turn.progress).foregroundStyle(.secondary)}
                        if !turn.next.isEmpty {Text(turn.next).font(.callout)}
                    }
                }
            }
            Section("Controls") {
                ForEach(item.log.indices.reversed(),id:\.self){i in
                    let event=item.log[i]
                    let device=desk.account?.devices.first(where:{$0.id==event.device})?.label ?? (event.device=="local" ? "Here":"Former device")
                    LabeledContent(event.kind.replacingOccurrences(of:"-",with:" ").capitalized) {
                        Text(device+" · "+event.at.asDate.formatted(date:.abbreviated,time:.standard))
                    }
                }
            }
        }.navigationTitle("Session history")
    }
}
