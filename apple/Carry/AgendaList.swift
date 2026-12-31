import SwiftUI

struct AgendaItemRow:View {
    @Bindable var desk:Desk
    let item:AgendaOccurrence
    let zone:TimeZone
    let overlap:Bool
    let edit:(AgendaDraft)->Void
    let resolve:(AgendaOpenings)->Void
    let restore:(AgendaTimeReturn)->Void
    private var canResolve:Bool {overlap && AgendaOpenings.supports(item,in:desk.book)}
    private func findTime() {
        guard let options=AgendaOpenings(item,in:desk.book,zone:zone) else {
            desk.message=String(localized:"This time has changed. Reopen the calendar to check it.")
            return
        }
        resolve(options)
    }
    private var series:AgendaSeries? {desk.book.events.first{$0.id==item.entry}}
    private var pending:Bool {desk.book.agenda.queue.contains{$0.projected.id==item.entry}}
    private var v:AgendaValue {item.value}
    private func open(_ scope:AgendaScope,shift:Int=0) {
        guard let series,series.version==item.version else {return}
        var draft=AgendaDraft(series,item,scope:scope)
        if shift != 0 {
            let cal=Calendar.agenda(zone)
            guard let day=cal.move(cal.dayKey(item.when),by:shift) else {return}
            draft.move(to:day,zone:zone)
        }
        edit(draft)
    }
    private func mark(_ state:AgendaState) {
        desk.scheduleEntries([.mark(state,item,next:item.progress?.next ?? "")])
    }
    var body:some View {
        HStack(alignment:.top,spacing:10) {
            Button {mark(item.state == .open ? .done:.open)} label:{
                Image(systemName:item.state == .done ? "checkmark.circle.fill":item.state == .open ? "circle":"minus.circle")
                    .font(.title2).frame(width:36,height:44)
            }.buttonStyle(.borderless)
                .accessibilityLabel((item.state == .open ? "Complete ":"Reopen ")+v.title)
            Button {open(.once)} label:{
                VStack(alignment:.leading,spacing:5) {
                    Label(item.clock(in:zone,locale:desk.book.region.locale),systemImage:v.kind.symbol)
                        .font(.caption.weight(.medium)).foregroundStyle(Color.pine)
                    Text(v.title).font(.body.weight(.medium)).strikethrough(item.state == .done)
                        .foregroundStyle(item.state == .open ? Color.primary:Color.secondary)
                    if !v.goal.isEmpty {Text(v.goal).font(.subheadline).foregroundStyle(.secondary).lineLimit(2)}
                    if let due=v.due {
                        Text("Due "+due.display(in:zone)).font(.footnote)
                            .foregroundStyle(item.isOverdue(at:Date()) ? Color.red:Color.secondary)
                    }
                    if let next=item.progress?.next,!next.isEmpty {Text("Next · "+next).font(.footnote)}
                    let attributes=[desk.account?.spaces.first(where:{$0.id==item.space})?.title,
                                    v.fixed ? "Pinned":nil,v.private ? "Private":nil,
                                    item.recurrenceNote,item.state == .open ? nil:item.state.rawValue.capitalized,
                                    pending ? "On device":nil].compactMap{$0}
                    if !attributes.isEmpty {Text(attributes.joined(separator:" · ")).font(.caption).foregroundStyle(.secondary)}
                    if overlap {Label("Time overlap",systemImage:"clock.badge.exclamationmark").font(.caption).foregroundStyle(.orange)}
                    if item.timeChanged {Text("Adjusted for daylight saving time").font(.caption)}
                }.frame(maxWidth:.infinity,alignment:.leading).contentShape(Rectangle())
            }.buttonStyle(.plain).accessibilityElement(children:.combine)
                .accessibilityHint("Edit this date").privacySensitive(v.private)
                .accessibilityActions {
                    if canResolve {Button("Resolve overlap"){findTime()}}
                }
            Menu {actions} label:{Image(systemName:"ellipsis.circle").frame(width:40,height:44)}
                .buttonStyle(.borderless).accessibilityLabel("Options for "+v.title)
        }.padding(.vertical,4)
    }
    @ViewBuilder private var actions:some View {
        if let series {
            if canResolve {
                Button("Resolve overlap",systemImage:"calendar.badge.clock"){findTime()}
            }
            if let preview=AgendaTimeReturn(item,in:desk.book,zone:zone) {
                Button("Review original time",systemImage:"clock.arrow.circlepath"){restore(preview)}
            }
            if item.canFocus {
                Button(desk.book.timer==nil ? "Start focus":"Return to focus",systemImage:"timer"){desk.showFocus(item)}.accessibilityIdentifier("Start focus in this task")
            }
            if series.repeating {
                Button("This date"){open(.once)}
                Button("This and future dates"){open(.future)}
                Button("Whole series"){open(.series)}
            } else {Button("Edit entry",systemImage:"pencil"){open(.series)}}
            if !v.fixed && item.state == .open {
                Button("Move to tomorrow",systemImage:"calendar.badge.clock"){open(.once,shift:1)}
                Button("Move one day earlier"){open(.once,shift:-1)}
            }
            if let note=v.note,desk.book.note(note)?.space==item.space {
                Button("Open linked note",systemImage:"doc.text"){desk.select(note);desk.panel=nil}
            }
            ForEach(AgendaState.allCases.filter{$0 != item.state},id:\.self){state in
                Button(state.action){mark(state)}
            }
            if series.last != nil && !pending {
                Button("Undo last change",systemImage:"arrow.uturn.backward"){Task {await desk.undoCalendar(series)}}
            }
        }
    }
}

struct CalendarQueue:View {
    @Bindable var desk:Desk
    let zone:TimeZone
    @State private var discarding:String?
    private var held:[PendingAgenda] {
        var shown=Set<String>()
        return desk.book.agenda.queue.filter {
            ($0.problem != nil || $0.device != desk.account?.device) && shown.insert($0.projected.id).inserted
        }
    }
    var body:some View {
        let queue=desk.book.agenda.queue
        if !queue.isEmpty {
            Section {
                ForEach(held) {pending in
                    let id=pending.projected.id
                    let local=queue.last(where:{$0.projected.id==id}) ?? pending
                    let saved=desk.account?.library?.calendar?.first{$0.id==id}
                    let index=local.call.command.index ?? 0
                    DisclosureGroup {
                        if let here=local.projected.occurrence(index,in:zone) {
                            preview("On device",here)
                        }
                        if let there=saved?.occurrence(index,in:zone) {preview("Workspace",there)}
                        if let issue=pending.problem {
                            Text(issue)
                            if local.projected.segments.first?.value.source==nil && local.projected.removed != true {
                                Button("Keep this date as a separate entry"){_=desk.resolveCalendar(id,resolution:.duplicate)}
                            }
                        } else {
                            Text("You saved this before signing in again. Check the dates before sending.")
                            Button("Resume calendar sync"){_=desk.resolveCalendar(id,resolution:.resume)}
                        }
                        Button("Discard local changes",role:.destructive){discarding=id}
                    } label:{Label("Review calendar change",systemImage:"exclamationmark.circle")}
                }
                if desk.book.nextCalendarChange != nil {
                    Button("Sync pending changes",systemImage:"arrow.triangle.2.circlepath"){Task {await desk.refresh()}}
                }
            } footer:{
                Text("\(queue.count) calendar changes saved on this device and waiting to sync.")
            }
            .disabled(desk.busy || !desk.stored)
            .confirmationDialog("Discard all unsent changes to this entry?",isPresented:Binding(
                get:{discarding != nil},set:{if !$0 {discarding=nil}}),titleVisibility:.visible,presenting:discarding) {id in
                    Button("Discard local changes",role:.destructive){_=desk.resolveCalendar(id,resolution:.discard)}
            }
        } else if desk.account==nil {
            Text("This calendar stays on this device.").font(.footnote).foregroundStyle(.secondary)
        } else if let refreshed=desk.book.refreshed {
            Text((desk.offline ? "Offline · ":"")+"Last synced "+refreshed.formatted(date:.abbreviated,time:.shortened))
                .font(.footnote).foregroundStyle(.secondary)
        }
    }

    private func preview(_ title:String,_ item:AgendaOccurrence)->some View {
        VStack(alignment:.leading,spacing:5) {
            Text(title).font(.caption).foregroundStyle(.secondary)
            Text(item.value.title)
            Text(item.value.start.display(in:zone)+" · "+item.state.rawValue.capitalized).font(.subheadline)
            if let due=item.value.due {Text("Due "+due.display(in:zone)).font(.footnote)}
        }.privacySensitive()
    }
}

struct TodayCalendar:View {
    @Bindable var desk:Desk
    var body:some View {
        TimelineView(.periodic(from:Date(),by:60)) {clock in
            let zone=AgendaSelection(desk.book).zone
            let calendar=Calendar.agenda(zone)
            let day=calendar.dateInterval(of:.day,for:clock.date) ?? DateInterval(start:clock.date,duration:86400)
            let open=desk.book.events.agenda(in:day,zone:zone).filter{$0.state == .open}
            let next=open.first{$0.end>clock.date}
            Button {
                _=desk.changeAgenda {book in
                    var selected=AgendaSelection(book)
                    selected=selected.chosen(clock.date)
                    selected.project=nil
                    selected.save(&book)
                }
                desk.panel = .calendar
            } label:{
                HStack(spacing:14){
                    VStack(spacing:1) {
                        Text(clock.date.agendaText(.dateTime.month(.abbreviated),in:zone,locale:desk.book.region.locale)).font(.caption.bold()).textCase(.uppercase)
                        Text(calendar.component(.day,from:clock.date),format:.number.grouping(.never)).font(.system(.title2,design:.serif,weight:.bold))
                    }.foregroundStyle(Color.pine).frame(width:48,height:56)
                        .background(Color.pine.opacity(0.1),in:RoundedRectangle(cornerRadius:12))
                    VStack(alignment:.leading,spacing:4) {
                        Text("Calendar").font(.headline)
                        if let next {
                            Text(next.value.title).lineLimit(2).privacySensitive(next.value.private)
                            Text(next.clock(in:zone,locale:desk.book.region.locale)).font(.footnote).foregroundStyle(.secondary)
                        } else {Text("Plan your day").font(.subheadline).foregroundStyle(.secondary)}
                    }
                    Spacer()
                    if !open.isEmpty {Text("\(open.count)").font(.subheadline.monospacedDigit())}
                    Image(systemName:"chevron.right").font(.caption.bold()).foregroundStyle(.secondary)
                }.padding(14).background(Color.paper,in:RoundedRectangle(cornerRadius:16))
            }.buttonStyle(.plain).accessibilityIdentifier("Today calendar")
        }
    }
}
