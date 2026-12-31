import SwiftUI

struct DayPlanView:View {
    @Bindable var desk:Desk
    @State private var selected:AgendaSelection
    @State private var evening=false
    @State private var requested=false
    @State private var pending:DayOffer?
    @State private var delay:AgendaOccurrence?
    @State private var editing:AgendaDraft?
    @State private var next:[String:String]=[:]
    @State private var warning=""
    @State private var confirmUndo:DayDecision?
    @State private var returnTime:AgendaTimeReturn?
    @Environment(\.dynamicTypeSize) private var size

    init(desk:Desk,selection:AgendaSelection) {
        self.desk=desk
        _selected=State(initialValue:selection)
    }
    private var zone:TimeZone {selected.zone}
    private var prefs:DayPreferences {desk.book.dayPreferences}
    var body:some View {
        let plan=DayPlan(desk.book,day:selected.day,zone:zone,requested:requested)
        List {
            Section {
                DatePicker("Day",selection:Binding(get:{selected.focus},set:{selected=selected.chosen($0);requested=false}),
                           displayedComponents:.date)
                    .environment(\.timeZone,zone).environment(\.calendar,selected.calendar)
                Picker("Plan or review",selection:$evening) {
                    Text("Plan").tag(false)
                    Text("Evening review").tag(true)
                }.pickerStyle(.segmented)
            } footer:{Text(zone.identifier)}
            if !desk.message.isEmpty || !desk.stored {Notice(desk:desk)}
            if !warning.isEmpty {Label(warning,systemImage:"exclamationmark.circle").foregroundStyle(.orange)}
            if evening {dailyReview(plan)} else {morning(plan)}
            history
        }
        .listSectionSpacing(.compact)
        .navigationTitle("Plan my day")
        .toolbar {
            ToolbarItem(placement:.primaryAction){
                NavigationLink {DaySettings(desk:desk,zone:zone)} label:{Label("Planning settings",systemImage:"slider.horizontal.3")}
            }
        }
        .sheet(item:$returnTime){preview in
            ReviewTimeReturn(desk:desk,preview:preview){date in selected=selected.chosen(date)}
                .tint(.pine)
        }
        .sheet(item:$editing){draft in
            NavigationStack {AgendaEditor(desk:desk,draft:draft,zone:zone)}.tint(.pine)
        }
        .alert("Apply this plan?",isPresented:Binding(get:{pending != nil},set:{if !$0 {pending=nil}}),presenting:pending){offer in
            Button("Keep editing",role:.cancel){}
            Button("Apply change"){choose(offer,offer.answer)}
        } message:{offer in Text(explanation(offer))}
        .alert("Class ran 40 minutes late?",isPresented:Binding(get:{delay != nil},set:{if !$0 {delay=nil}}),presenting:delay){item in
            Button("Cancel",role:.cancel){}
            Button("Extend this class"){extend(item)}
        } message:{item in Text("Extend "+item.value.title+" by 40 minutes on this date. Other fixed times stay in place. Review new study times afterwards.")}
        .alert("Undo this change?",isPresented:Binding(get:{confirmUndo != nil},set:{if !$0 {confirmUndo=nil}}),presenting:confirmUndo){decision in
            Button("Cancel",role:.cancel){}
            Button("Undo"){undo(decision)}
        } message:{decision in Text("Return to "+decision.before.display(in:zone)+(decision.followUp==nil ? ".":" and remove the additional block."))}
    }

    @ViewBuilder private func morning(_ plan:DayPlan)->some View {
        Section {
            VStack(alignment:.leading,spacing:10){
                Text("First priority").font(.caption.bold()).foregroundStyle(Color.pine)
                Text(plan.offers.first?.item.value.title ?? "No flexible work selected")
                    .font(.system(.title2,design:.serif,weight:.semibold))
                if let first=plan.offers.first?.slots.first {Text(first.text(in:zone)).font(.body.monospacedDigit())}
                if let next=plan.next {Label(next,systemImage:"pin").font(.footnote)}
                let layout=size.isAccessibilitySize ? AnyLayout(VStackLayout(alignment:.leading)):AnyLayout(HStackLayout(spacing:24))
                layout {
                    stat("Available",plan.free)
                    stat("Spare",plan.spare)
                    stat("Shortfall",plan.shortage,alert:plan.shortage>0)
                }.padding(.top,4)
            }.padding(.vertical,8)
        } footer:{
            Text("Times include your preferred hours and breaks. This plan never moves an appointment or changes a deadline on its own.")
        }
        let classes=plan.review.filter{$0.value.kind == .class && $0.state == .open}
        if !classes.isEmpty {
            Section("Running late") {
                ForEach(classes){item in
                    Button {delay=item} label:{
                        VStack(alignment:.leading,spacing:3) {
                            Text(item.value.title).foregroundStyle(.primary)
                            Text("Extend 40 min · "+item.clock(in:zone)).font(.subheadline)
                        }
                    }
                }
            }
        }
        Section {
            ForEach(plan.offers){offer in
                VStack(alignment:.leading,spacing:9){
                    Text(offer.item.value.title).font(.headline)
                    Text("Planned "+offer.item.clock(in:zone)+" · \(offer.desired) min needed").font(.footnote)
                    if let due=offer.item.value.due {Text("Due "+due.display(in:zone)).font(.footnote.weight(.medium))}
                    if let observation=offer.observed {
                        Text("Based on a \(observation.minutes)-minute session on "+observation.at.formatted(date:.abbreviated,time:.omitted))
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    ForEach(offer.slots.indices,id:\.self){i in
                        Label(offer.slots[i].text(in:zone),systemImage:"clock").font(.subheadline.weight(.medium)).foregroundStyle(Color.pine)
                    }
                    Text(offer.reason).font(.subheadline)
                    if offer.missing>0 {Text("\(offer.missing) minutes still needed").font(.footnote.bold()).foregroundStyle(.orange)}
                    HStack {
                        if offer.moves {
                            Button(offer.answer == .split ? "Review split":offer.answer == .shortened ? "Review shorter block":"Review move"){
                                pending=offer
                            }.buttonStyle(.borderedProminent)
                        }
                        Menu("Options"){
                            if let series=desk.book.events.first(where:{$0.id==offer.item.entry}) {
                                Button("Choose a time"){editing=AgendaDraft(series,offer.item,scope:.once)}
                            }
                            Button("Keep current time"){choose(offer,.kept)}
                            Button("Decline suggestion"){choose(offer,.declined)}
                        }.buttonStyle(.bordered)
                    }
                }.padding(.vertical,6)
            }
            Button(requested ? "Use my planning settings":"Reconsider all flexible work"){
                requested.toggle()
            }
        } header:{Text("Study plan")}
    }

    private func stat(_ name:String,_ minutes:Int,alert:Bool=false)->some View {
        VStack(alignment:.leading,spacing:4) {
            Text(name).font(.caption).foregroundStyle(.secondary)
            Text("\(minutes) min").font(.subheadline.monospacedDigit().bold()).foregroundStyle(alert ? .orange:Color.primary)
        }.accessibilityElement(children:.combine)
    }

    @ViewBuilder private func dailyReview(_ plan:DayPlan)->some View {
        let done=plan.review.filter{$0.state == .done}
        let skipped=plan.review.filter{$0.state == .skipped || $0.state == .cancelled}
        let unfinished=plan.review.filter{$0.state == .open}
        Section("Today") {
            LabeledContent("Finished",value:String(done.count))
            LabeledContent("Skipped or cancelled",value:String(skipped.count))
            LabeledContent("Unfinished",value:String(unfinished.count))
            LabeledContent("Overdue",value:String(unfinished.filter{$0.isOverdue(at:Date())}.count))
        }
        ForEach(plan.review){item in
            Section(item.value.title){
                Text(item.state.rawValue.capitalized+(item.isOverdue(at:Date()) ? " · Overdue":"")+" · "+item.clock(in:zone))
                if let previous=item.progress?.next,!previous.isEmpty {Text("Next · "+previous)}
                TextField("Next action",text:Binding(get:{next[item.id] ?? item.progress?.next ?? ""},set:{next[item.id]=$0}),axis:.vertical)
                if next[item.id] != nil && next[item.id] != item.progress?.next {
                    Button("Save next action"){record(item,item.state)}
                }
                if item.state == .open {
                    Button("Mark complete"){record(item,.done)}
                    Button("Skip this date"){record(item,.skipped)}
                    if !item.value.fixed,let day=selected.calendar.move(selected.day,by:1),
                       let series=desk.book.events.first(where:{$0.id==item.entry}) {
                        Button("Review tomorrow’s time"){
                            var draft=AgendaDraft(series,item,scope:.once)
                            draft.move(to:day,zone:zone)
                            editing=draft
                        }
                    }
                } else {Button("Reopen"){record(item,.open)}}
            }
        }
        Button("Plan the following day",systemImage:"sunrise") {
            if let day=selected.calendar.move(selected.day,by:1) {selected.day=day;evening=false;requested=false}
        }
    }

    private func record(_ item:AgendaOccurrence,_ state:AgendaState){
        if desk.scheduleEntries([.mark(state,item,next:next[item.id] ?? item.progress?.next ?? "")]){
            next.removeValue(forKey:item.id)
        }
    }
    private func explanation(_ offer:DayOffer)->String {
        var lines=[offer.item.value.title,"From "+offer.item.clock(in:zone)]
        lines+=offer.slots.map{$0.text(in:zone)}
        if let due=offer.item.value.due {lines.append("Deadline stays "+due.display(in:zone))}
        if !offer.item.value.reminders.isEmpty {
            let leads=offer.item.value.reminders.sorted().map{String($0)}.joined(separator:", ")
            let anchor=offer.item.value.due == nil ? String(localized:"Reminders move with the new start."):
                String(localized:"Reminders stay tied to the deadline.")
            lines.append(anchor+" "+leads+" min")
        }
        if offer.missing>0 {lines.append("\(offer.missing) minutes still need a place.")}
        return lines.joined(separator:"\n")
    }
    private func choose(_ offer:DayOffer,_ answer:DayDecision.Answer) {
        warning=""
        if desk.changeAgenda({book in try book.recordChoice(offer,day:selected.day,zone:zone,choice:answer)}) {
            requested=false
            Task {await desk.refresh(quiet:true)}
        } else {warning=desk.message}
    }
    private func extend(_ item:AgendaOccurrence) {
        guard let series=desk.book.events.first(where:{$0.id==item.entry && $0.version==item.version}) else {
            warning="The class changed. Check the new timetable.";return
        }
        var draft=AgendaDraft(series,item,scope:.once)
        draft.value.minutes+=40
        if desk.scheduleEntries([draft.command]) {requested=false;warning=""}
    }

    @ViewBuilder private var history:some View {
        let items=(desk.book.agenda.planHistory ?? []).reversed().filter{$0.day==selected.day && !prefs.excluded.contains($0.space)}
        if !items.isEmpty {
            Section("Your decisions on this device") {
                ForEach(items){decision in
                    if let series=desk.book.events.first(where:{$0.id==decision.entry}),
                       let entry=series.occurrence(decision.index,in:zone) {
                        VStack(alignment:.leading,spacing:5) {
                            Text(entry.value.title).font(.headline)
                            let label=decision.restoredFrom==nil ? decision.answer.rawValue.capitalized:String(localized:"Restored original time")
                            Text(label+" · "+decision.at.formatted(date:.omitted,time:.shortened))
                            if let after=decision.after {
                                Text(decision.before.display(in:zone)+" → "+after.display(in:zone)).font(.caption)
                                if series.last==decision.operation,decision.operation != nil {
                                    Button("Undo change"){confirmUndo=decision}
                                        .disabled(desk.busy || !desk.book.agenda.queue.isEmpty)
                                } else if let preview=AgendaTimeReturn(entry,in:desk.book,zone:zone),preview.decision.id==decision.id {
                                    Button("Review original time"){returnTime=preview}
                                } else if entry.value.start==decision.before && decision.before != after {
                                    Text("At the original time").font(.footnote)
                                } else {Text("Changed since this decision. Review current times and reminders before editing.").font(.footnote)}
                            }
                        }
                    }
                }
            }
        }
    }
    private func undo(_ decision:DayDecision) {
        guard let series=desk.book.events.first(where:{$0.id==decision.entry && $0.last==decision.operation}),
              !desk.busy,desk.stored,desk.book.agenda.queue.isEmpty else {
            warning="The schedule changed. Review current times and reminders.";return
        }
        if let follow=decision.followUp {
            guard let second=desk.book.events.first(where:{$0.id==follow && $0.version==1 && $0.removed != true}),
                  second.space==series.space else {warning="The second block changed. Review both blocks before undoing.";return}
            if desk.session != nil {
                Task {await desk.undoCalendar(series,companion:second.id)}
                return
            }
            _=desk.scheduleEntries([AgendaCommand(kind:.remove,id:second.id,space:second.space,version:second.version),
                                    AgendaCommand(kind:.undo,id:series.id,space:series.space,version:series.version,change:series.last)])
        } else {Task {await desk.undoCalendar(series)}}
    }
}

private struct DaySettings:View {
    @Bindable var desk:Desk
    let zone:TimeZone
    private var settings:DayPreferences {desk.book.dayPreferences}
    private func binding<T>(_ key:WritableKeyPath<DayPreferences,T>)->Binding<T> {
        Binding(get:{settings[keyPath:key]},set:{value in
            _=desk.changeAgenda{book in
                var next=book.dayPreferences
                next[keyPath:key]=value
                if !next.learn {book.agenda.observations=nil}
                book.agenda.preferences=next
            }
        })
    }
    private func clock(_ minute:Int)->String {String(format:"%02d:%02d",minute/60,minute%60)}
    var body:some View {
        Form {
            Section("Preferred hours · "+zone.identifier) {
                Stepper("From "+clock(settings.begin),value:binding(\.begin),in:0...max(0,settings.finish-15),step:15)
                Stepper("Until "+clock(settings.finish),value:binding(\.finish),in:min(1440,settings.begin+15)...1440,step:15)
                Stepper("Between blocks · \(settings.between) min",value:binding(\.between),in:0...60,step:5)
            }
            Section {
                Picker("Replan automatically",selection:binding(\.scope)){
                    ForEach(DayPreferences.Scope.allCases,id:\.self){scope in Text(scope.rawValue).tag(scope)}
                }
                Toggle("Use previous focus lengths",isOn:binding(\.learn))
            } footer:{
                Text("Only suggestions update automatically. You approve every move. Turning duration learning off removes the timing examples used for planning on this device.")
            }
            if let account=desk.account {
                Section {
                    ForEach(account.spaces){space in
                        Toggle(space.title,isOn:Binding(get:{!settings.excluded.contains(space.id)},set:{include in
                            var excluded=settings.excluded
                            if include {excluded.remove(space.id)} else {excluded.insert(space.id)}
                            binding(\.excluded).wrappedValue=excluded
                        }))
                    }
                } header:{Text("Plan work in")} footer:{Text("Excluded spaces still reserve busy time. Their titles stay out of suggestions.")}
            }
        }.navigationTitle("Planning settings")
    }
}
