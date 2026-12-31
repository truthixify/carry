import SwiftUI

// All four calendar views use the same interval boundaries. A class that
// crosses midnight appears on both days but has one identity and one history.
struct AgendaWindow {
    let selection:AgendaSelection
    let days:[Date]
    let items:[AgendaOccurrence]
    var byDay:[String:[AgendaOccurrence]]=[:]
    var overlaps:Set<String>=[]
    var unplanned:[(Space,ProjectTask)]=[]

    init(_ book:Notebook,_ selection:AgendaSelection) {
        self.selection=selection
        days=selection.dates
        let events=book.events
        let all=events.agenda(in:selection.range,zone:selection.zone)
        items=all.filter{selection.project==nil || $0.space==selection.project}
        var last:AgendaOccurrence?
        // The longest open interval is sufficient to flag every clash.
        for event in all where event.blocksTime {
            if let last,last.overlaps(event) {
                overlaps.insert(event.id)
                overlaps.insert(last.id)
            }
            if last==nil || event.end>last!.end {last=event}
        }
        let cal=selection.calendar
        for event in items {
            var day=max(cal.startOfDay(for:event.when),selection.range.start)
            let end=min(event.end,selection.range.end)
            while day<end {
                byDay[cal.dayKey(day),default:[]].append(event)
                guard let next=cal.date(byAdding:.day,value:1,to:day),next>day else {break}
                day=next
            }
        }
        let scheduled=Set(events.filter{$0.removed != true}.map(\.id))
        for space in book.account?.spaces ?? [] where selection.project==nil || selection.project==space.id {
            for task in space.details.tasks where !task.done && !scheduled.contains(task.id) {
                if let note=task.note,book.note(note)?.space != space.id {continue}
                unplanned.append((space,task))
            }
        }
    }
    func day(_ date:Date)->[AgendaOccurrence] {byDay[selection.calendar.dayKey(date)] ?? []}
    var visibleDates:[Date] {
        switch selection.mode {
        case .month:return [selection.focus]
        case .agenda:return days.filter{!day($0).isEmpty}
        case .day,.week:return days
        }
    }
    func moving(_ item:AgendaOccurrence,to day:String,in book:Notebook)->AgendaDraft? {
        guard item.state == .open,!item.value.fixed,selection.calendar.fromDay(day) != nil,
              let series=book.events.first(where:{$0.id==item.entry && $0.version==item.version}) else {return nil}
        var draft=AgendaDraft(series,item,scope:.once)
        draft.move(to:day,zone:selection.zone)
        return draft
    }
}

struct CalendarDesk:View {
    @Bindable var desk:Desk
    @State private var selected:AgendaSelection
    @State private var editing:AgendaDraft?
    @State private var resolving:AgendaOpenings?
    @State private var returnTime:AgendaTimeReturn?
    @State private var showDate=false
    @State private var dragKey=UUID().uuidString
    @Environment(\.dynamicTypeSize) private var size
    init(desk:Desk) {
        self.desk=desk
        _selected=State(initialValue:AgendaSelection(desk.book))
    }
    private var space:String? {
        if desk.account==nil {return AgendaStore.local}
        return selected.project ?? desk.space?.id ?? desk.account?.spaces.first?.id
    }
    private func newEntry(_ date:Date) {
        guard let space else {desk.panel = .space;return}
        var draft=AgendaDraft(space:space,day:selected.calendar.dayKey(date),zone:selected.zone)
        if let preferences=desk.book.alerts.preferences {draft.value.reminders=[preferences.lead]}
        editing=draft
    }
    var body:some View {
        let window=AgendaWindow(desk.book,selected)
        List {
            if !desk.message.isEmpty || !desk.stored {Notice(desk:desk)}
            Section {
                controls
                if selected.mode == .month || selected.mode == .week {
                    AgendaGrid(window:window,chosen:$selected,receive:{drop($0,at:$1,in:window)})
                }
            }.listRowBackground(Color.paper)
            Section {
                NavigationLink {DayPlanView(desk:desk,selection:selected)} label:{
                    Label("Plan my day",systemImage:"sun.and.horizon")
                }
                Button(desk.book.timer==nil ? "Start focus":"Return to focus",systemImage:"timer"){desk.showFocus()}
            }
            if let id=desk.alertAgendaID,let task=window.items.first(where:{$0.id==id}) {
                Section("From Notifications") {
                    AgendaItemRow(desk:desk,item:task,zone:selected.zone,overlap:window.overlaps.contains(id),edit:{editing=$0},resolve:{resolving=$0},restore:{returnTime=$0})
                    Button("Return to notifications"){
                        desk.alertAgendaID=nil
                        desk.showAlerts(desk.alertSelection,group:desk.selectedAlertGroup)
                    }
                }
            }
            CalendarQueue(desk:desk,zone:selected.zone)
            if space==nil {
                Section {
                    Button("Create a space"){desk.panel = .space}
                } footer:{Text("Choose where to save your first calendar entry.")}
            } else {
                timeline(window)
                if !window.unplanned.isEmpty {
                    Section("Tasks without a time") {
                        ForEach(window.unplanned.indices,id:\.self){index in
                            let (space,task)=window.unplanned[index]
                            Button {
                                editing=AgendaDraft(space:space.id,day:selected.day,zone:selected.zone,task:task)
                            } label:{
                                Label {
                                    VStack(alignment:.leading,spacing:4){
                                        Text(task.title).foregroundStyle(.primary)
                                        Text(space.title+(task.due.map{" · Due "+$0} ?? "")).font(.caption).foregroundStyle(.secondary)
                                    }
                                } icon:{ Image(systemName:"calendar.badge.plus") }
                            }
                        }
                    }
                }
            }
        }
        .listSectionSpacing(.compact)
        .refreshable{await desk.refresh()}
        .toolbar {
            ToolbarItem(placement:.topBarTrailing) {
                NavigationLink {AgendaFiles(desk:desk,selection:selected)} label:{
                    Label("Calendar files",systemImage:"arrow.up.arrow.down")
                }
            }
            ToolbarItem(placement:.primaryAction) {
                Button("New calendar entry",systemImage:"plus"){newEntry(selected.focus)}
                    .disabled(!desk.stored).keyboardShortcut("n",modifiers:[.command,.shift])
            }
        }
        .onChange(of:selected){_,next in
            _=desk.changeAgenda {next.save(&$0)}
        }
        .onChange(of:desk.book.region){before,after in
            selected.region=after
            if before.zone != after.zone {selected.zone=after.timeZone}
        }
        .onChange(of:desk.account?.spaces.map(\.id)) {
            if let project=selected.project,desk.account?.spaces.contains(where:{$0.id==project}) != true {
                selected.project=nil
            }
        }
        .sheet(item:$returnTime){preview in
            ReviewTimeReturn(desk:desk,preview:preview) {date in
                selected=selected.chosen(date)
            }.tint(.pine)
        }
        .sheet(item:$resolving){openings in
            ResolveOverlap(desk:desk,openings:openings) {date in
                selected=selected.chosen(date)
            }.tint(.pine)
        }
        .sheet(item:$editing){item in
            NavigationStack {
                AgendaEditor(desk:desk,draft:item,zone:selected.zone){stamp,project in
                    if let date=stamp.instant(adjustGap:true,displayDayIn:selected.zone){selected=selected.chosen(date)}
                    if selected.project != nil {selected.project=project}
                }
            }.tint(.pine).interactiveDismissDisabled()
        }
    }

    @ViewBuilder private var controls:some View {
        let layout=size.isAccessibilitySize ? AnyLayout(VStackLayout(alignment:.leading)):AnyLayout(HStackLayout())
        VStack(alignment:.leading,spacing:10) {
            layout {
                Button {showDate.toggle()} label:{
                    HStack(alignment:.firstTextBaseline) {
                        Text(selected.header).font(.system(.title3,design:.serif,weight:.semibold))
                        Image(systemName:showDate ? "chevron.up":"chevron.down").font(.caption)
                    }
                }.buttonStyle(.plain).accessibilityHint("Choose a date")
                Spacer(minLength:0)
                HStack(spacing:0){
                    Button("Previous period",systemImage:"chevron.left"){selected.step(-1)}
                        .labelStyle(.iconOnly).frame(minWidth:36,minHeight:44).keyboardShortcut(.leftArrow,modifiers:.command)
                    Button("Today"){selected=selected.chosen(Date())}.frame(minHeight:44).keyboardShortcut("t",modifiers:.command)
                    Button("Next period",systemImage:"chevron.right"){selected.step(1)}
                        .labelStyle(.iconOnly).frame(minWidth:36,minHeight:44).keyboardShortcut(.rightArrow,modifiers:.command)
                }.buttonStyle(.borderless).font(.subheadline.weight(.medium))
            }
            if showDate {
                DatePicker("Jump to date",selection:Binding(get:{selected.focus},set:{selected=selected.chosen($0);showDate=false}),
                           displayedComponents:.date).datePickerStyle(.graphical)
                    .environment(\.timeZone,selected.zone).environment(\.calendar,selected.calendar)
            }
            Picker("Calendar view",selection:$selected.mode) {
                ForEach(AgendaLayout.allCases,id:\.self){mode in Text(LocalizedStringKey(mode.rawValue)).tag(mode)}
            }.pickerStyle(.segmented)
            layout {
                NavigationLink {
                    AgendaZonePicker(selection:$selected.zone)
                } label:{
                    Label(selected.zone.identifier.replacingOccurrences(of:"_",with:" "),systemImage:"globe")
                        .font(.footnote).foregroundStyle(Color.pine)
                }.buttonStyle(.borderless)
                if let account=desk.account,!account.spaces.isEmpty {
                    Spacer(minLength:0)
                    Menu {
                        Picker("Filter project",selection:$selected.project) {
                            Text("All spaces").tag(nil as String?)
                            ForEach(account.spaces){space in Text(space.title).tag(space.id as String?)}
                        }
                    } label:{
                        Label(account.spaces.first{$0.id==selected.project}?.title ?? "All spaces",systemImage:"line.3.horizontal.decrease")
                            .font(.footnote).lineLimit(1)
                    }.buttonStyle(.borderless)
                }
            }
        }.padding(.vertical,3)
    }

    @ViewBuilder private func timeline(_ view:AgendaWindow)->some View {
        if view.visibleDates.isEmpty {
            Section {
                Button("Add to "+selected.day,systemImage:"calendar.badge.plus"){newEntry(selected.focus)}
            } header:{Text("No plans in this fortnight")}
        }
        ForEach(view.visibleDates,id:\.self){date in
            let entries=view.day(date)
            Section {
                if entries.isEmpty {
                    Button("Add an entry",systemImage:"plus"){newEntry(date)}.font(.subheadline)
                }
                ForEach(entries){item in
                    let row=AgendaItemRow(desk:desk,item:item,zone:selected.zone,
                                          overlap:view.overlaps.contains(item.id),edit:{editing=$0},resolve:{resolving=$0},restore:{returnTime=$0})
                    if item.state == .open && !item.value.fixed {
                        row.draggable(token(item)) {Label("Move entry",systemImage:"calendar")}
                    } else {row}
                }
            } header:{
                HStack{
                    Text(selected.region.date(date,in:selected.zone,weekday:true))
                        .font(.subheadline.weight(.semibold)).textCase(nil).foregroundStyle(.primary)
                    Spacer()
                    if !entries.isEmpty {
                        Button("Add on this date",systemImage:"plus"){newEntry(date)}.labelStyle(.iconOnly)
                            .frame(minWidth:40,minHeight:38)
                    }
                }.contentShape(Rectangle()).dropDestination(for:String.self){strings,_ in drop(strings,at:date,in:view)}
            }
        }
    }

    // Dragging out of Carry must never export notes, calendar IDs or titles.
    private func token(_ item:AgendaOccurrence)->String {
        dragKey+"-"+String(item.id.hashValue)+"-"+String(item.version)
    }
    private func drop(_ strings:[String],at date:Date,in window:AgendaWindow)->Bool {
        guard strings.count==1,let item=window.items.first(where:{token($0)==strings[0]}),
              let draft=window.moving(item,to:selected.calendar.dayKey(date),in:desk.book) else {return false}
        editing=draft
        return true
    }
}

private struct AgendaGrid:View {
    let window:AgendaWindow
    @Binding var chosen:AgendaSelection
    let receive:([String],Date)->Bool
    private let columns=Array(repeating:GridItem(.flexible(),spacing:2),count:7)
    var body:some View {
        let days=window.days
        let cal=chosen.calendar
        LazyVGrid(columns:columns,spacing:4) {
            ForEach(0..<7,id:\.self){index in
                Text(cal.veryShortStandaloneWeekdaySymbols[(index+cal.firstWeekday-1)%7])
                    .font(.caption.bold()).foregroundStyle(.secondary).accessibilityHidden(true)
            }
            if let first=days.first {
                ForEach(0..<chosen.column(first),id:\.self){_ in Color.clear.frame(height:1)}
            }
            ForEach(days,id:\.self){day in
                let selected=cal.dayKey(day)==chosen.day
                let entries=window.day(day).filter{$0.state == .open}
                let clash=entries.contains{window.overlaps.contains($0.id)}
                Button {
                    chosen=chosen.chosen(day)
                    if chosen.mode == .week {chosen.mode = .day}
                } label:{
                    VStack(spacing:5) {
                        Text(cal.component(.day,from:day),format:.number.grouping(.never)).font(.subheadline.monospacedDigit().weight(.medium))
                            .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
                        HStack(spacing:3){
                            ForEach(0..<min(3,entries.count),id:\.self){_ in Circle().frame(width:4,height:4)}
                        }.frame(height:4).foregroundStyle(selected ? Color.white:(clash ? Color.orange:Color.pine))
                    }.frame(maxWidth:.infinity,minHeight:44)
                        .foregroundStyle(selected ? Color.white:Color.primary)
                        .background(selected ? Color.pine:(cal.isDateInToday(day) ? Color.pine.opacity(0.12):Color.clear),
                                    in:RoundedRectangle(cornerRadius:10))
                }.buttonStyle(.plain)
                    .accessibilityLabel(day.agendaText(.dateTime.weekday(.wide).month(.wide).day(),in:chosen.zone,locale:chosen.region.locale))
                    .accessibilityValue("\(entries.count) entries"+(clash ? ", overlap":""))
                    .accessibilityAddTraits(selected ? .isSelected:[])
                    .dropDestination(for:String.self){values,_ in receive(values,day)}
            }
        }
    }
}
