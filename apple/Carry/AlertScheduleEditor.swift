import SwiftUI

struct AlertEdit:Identifiable {
    var id=newID()
    var original:AlertSchedule?
    var kind:AlertSpec.Kind
    var firstDay:String?
    var single=false
    init(_ kind:AlertSpec.Kind,original:AlertSchedule?=nil) {
        self.kind=kind;self.original=original
    }
    init?(_ rule:AlertSchedule,ref:AlertRef,single:Bool) {
        guard ref.id==rule.id,let day=ref.scheduleDay,let source=rule.segment(on:day),
              !source.weekdays.isEmpty,rule.slot(on:day)?.version==ref.version else {return nil}
        original=rule;kind=source.kind;firstDay=day;self.single=single
    }
    var initial:AlertSpec? {
        guard let original,let firstDay else {return original?.segments.first}
        if single {return original.spec(on:firstDay)?.only(on:firstDay)}
        return original.segment(on:firstDay)?.starting(on:firstDay)
    }
    func current(_ box:AlertBox)->Bool {
        guard let original else {return !box.schedules.contains{$0.id==id}}
        guard box.schedules.first(where:{$0.id==original.id})==original,original.cancelled != true else {return false}
        if let firstDay {return !box.stopped(original.id,day:firstDay)}
        return true
    }
    func change(_ spec:AlertSpec,in book:Notebook)->AlertChange? {
        guard current(book.alerts),spec.valid,spec.kind==kind,book.alertJournal.valid(for:book.account),
              firstDay==nil || spec.day==firstDay,(!single || spec.weekdays.isEmpty),
              Set(spec.devices).count==spec.devices.count,spec.devices.count<=20,spec.spaces.count<=100 else {return nil}
        if let account=book.account {
            let devices=account.devices.filter{["iPhone","iPad"].contains($0.label)}.map(\.id)
            guard Set(spec.devices).isSubset(of:devices),Set(spec.spaces).isSubset(of:account.spaces.map(\.id)) else {return nil}
        } else if spec.devices != [book.focusDevice] || !spec.spaces.isEmpty {return nil}
        return AlertChange(kind:.schedule,base:original?.version ?? 0,id:original?.id ?? id,
                           spec:spec,future:firstDay != nil && !single,single:single ? true:nil)
    }
}

struct AlertScheduleEditor:View {
    @Bindable var desk:Desk
    let edit:AlertEdit
    @State private var spec:AlertSpec
    @State private var owner:String
    @State private var device:String
    @State private var confirm=false
    @Environment(\.dismiss) private var dismiss
    init(desk:Desk,edit:AlertEdit) {
        self.desk=desk;self.edit=edit
        let tomorrow=Calendar.agenda(.current).date(byAdding:.day,value:1,to:Date()) ?? Date()
        var start=AlertSpec(kind:edit.kind,title:edit.kind.title,day:Calendar.agenda(.current).dayKey(tomorrow),
                            devices:[desk.book.focusDevice],alarm:edit.kind == .wake)
        if edit.kind == .morning || edit.kind == .evening {
            start.weekdays=[1,2,3,4,5]
            start.minute=edit.kind == .morning ? 450:1200
            start.spaces=desk.account?.spaces.map(\.id) ?? []
        }
        if edit.kind == .wake {start.spaces=desk.account?.spaces.map(\.id) ?? []}
        _owner=State(initialValue:desk.book.owner)
        _device=State(initialValue:desk.book.focusDevice)
        _spec=State(initialValue:edit.initial ?? start)
    }
    private var mode:AlertDelivery {desk.book.alerts.prefs.mode(spec.kind.family)}
    private var route:String {
        if mode == .muted {return "This category is muted."}
        if mode == .inbox {return "Saved in Carry only. Check category preferences to allow delivery."}
        let device=desk.book.alertJournal.settings
        if !spec.devices.contains(desk.book.focusDevice) {return "Waiting for the selected device to confirm."}
        if device.disabled.contains(spec.kind.family) {return "This category is off on this device."}
        if spec.alarm {
            return device.alarmAccess.canSchedule && device.alarms ? "Requests a native alarm. Check confirmation after saving.":"Alarms unavailable here. Enable alarms, choose a reminder or use Clock."
        }
        return device.permission.canSchedule && device.notifications ? "Requests a local reminder. Check confirmation after saving.":"Reminders off here. Your plan will still be saved."
    }
    private var preview:[AgendaStamp] {
        let today=Calendar.agenda(spec.travels ? .current:TimeZone(identifier:spec.zone) ?? .current).dayKey(Date())
        let start=max(today,spec.day)
        var result=[AgendaStamp]()
        for i in 0...22 {
            guard let day=Calendar.civil.move(start,by:i),spec.dayAllowed(day) else {continue}
            let time=spec.stamp(day,local:.current)
            if let date=time.instant(adjustGap:true),date>Date() {result.append(time)}
            if result.count==3 {break}
        }
        return result
    }
    private var stale:Bool {
        desk.locked || !desk.stored || owner != desk.book.owner || device != desk.book.focusDevice ||
            !edit.current(desk.book.alerts)
    }
    private var scope:String {
        if edit.single {return "Only this date changes. Other dates keep their reminders."}
        if edit.firstDay != nil {return "This date and later dates will use the new schedule. Earlier dates stay the same."}
        return "This replaces the full schedule, including individually edited times. Skipped dates stay skipped."
    }
    private var removedSpaces:Set<String> {
        Set(spec.spaces).subtracting(desk.account?.spaces.map(\.id) ?? [])
    }
    private func save() {
        guard !stale,!preview.isEmpty,let change=edit.change(spec,in:desk.book),desk.alertChange(change) else {return}
        if desk.alertSelection != nil {
            let updated=AlertPlan(desk.book).events.first{$0.ref.origin == .schedule && $0.ref.id==change.id &&
                $0.ref.scheduleDay==spec.day && !$0.ended}
            desk.showAlerts(updated?.id)
        }
        dismiss()
    }
    var body:some View {
        NavigationStack {
            Form {
                Section {
                    HStack {
                        TextField("Label",text:$spec.title).submitLabel(.done).accessibilityIdentifier("Alert label")
                        if !spec.title.isEmpty {
                            Button {spec.title=""} label:{
                                Image(systemName:"xmark.circle.fill").foregroundStyle(.secondary)
                                    .frame(minWidth:44,minHeight:44)
                            }.buttonStyle(.borderless).accessibilityLabel("Clear label")
                        }
                    }
                    if let day=edit.firstDay {
                        LabeledContent(edit.single ? "Only on":"Starting on",value:day)
                            .accessibilityIdentifier("schedule.scope.day")
                    } else {
                        DatePicker("First date",selection:Binding(get:{Calendar.civil.fromDay(spec.day) ?? Date()},
                            set:{spec.day=Calendar.civil.dayKey($0)}),displayedComponents:.date).environment(\.timeZone,.gmt)
                    }
                    AlertTimePicker(label:"Time",value:$spec.minute)
                    Toggle("Follow local time",isOn:$spec.travels)
                    if !spec.travels {AlertZoneField(zone:$spec.zone)}
                    Picker("Repeated hour",selection:$spec.late) {
                        Text("First").tag(false);Text("Second").tag(true)
                    }
                }
                if !edit.single {repeatDays}
                Section {
                    if spec.kind == .wake {
                        Picker("Delivery",selection:$spec.alarm) {
                            Text("Native alarm").tag(true)
                            Text("Reminder").tag(false)
                        }.onChange(of:spec.alarm){if !spec.alarm {spec.overrideQuiet=false}}
                        if spec.alarm {
                            Toggle("Ring during Carry quiet hours",isOn:$spec.overrideQuiet)
                            LabeledContent("Sound",value:"System alarm")
                        }
                    }
                    Stepper("Snooze · \(spec.snooze) min",value:$spec.snooze,in:1...180)
                    AlertDevices(desk:desk,selected:$spec.devices)
                    if !removedSpaces.isEmpty {
                        Button("Remove unavailable projects"){let missing=removedSpaces;spec.spaces.removeAll{missing.contains($0)}}
                    }
                } header:{Text("Delivery")} footer:{Text(route)}
                if [.morning,.evening,.departure,.wake].contains(spec.kind),let account=desk.account {
                    Section("Include these projects"){
                        ForEach(account.spaces){project in
                            Toggle(project.title,isOn:Binding(get:{spec.spaces.contains(project.id)},set:{on in
                                spec.spaces.removeAll{$0==project.id}
                                if on {spec.spaces.append(project.id)}
                            }))
                        }
                    }
                }
                let times=preview
                Section("Next times") {
                    ForEach(times,id:\.self){stamp in
                        VStack(alignment:.leading) {
                            Text(stamp.display(in:stamp.timeZone ?? .current)+" · "+stamp.zone)
                            if stamp.instant()==nil {Text("Clock gap · shifted to a valid time").foregroundStyle(.orange)}
                            if stamp.ambiguous {Text(spec.late ? "Second occurrence":"First occurrence")}
                            if !spec.overrideQuiet,let date=stamp.instant(adjustGap:true),
                               let release=desk.book.alerts.prefs.nextAllowed(date,local:.current),release>date {
                                Text("Quiet hours · held until "+release.formatted()).foregroundStyle(.orange)
                            }
                        }
                    }
                    if times.isEmpty {Text("Choose a time in the future.")}
                    if stale {Text("The schedule changed. Close and review the latest version.")}
                    if edit.original != nil {Text(desk.book.region.label(scope)).font(.footnote)}
                    Button("Review schedule"){confirm=true}
                        .disabled(times.isEmpty || stale || edit.change(spec,in:desk.book)==nil)
                }
            }.navigationTitle(edit.kind.title).navigationBarTitleDisplayMode(.inline)
                .toolbar{ToolbarItem(placement:.cancellationAction){Button("Cancel"){dismiss()}}}
                .confirmationDialog("Save this schedule?",isPresented:$confirm,titleVisibility:.visible){
                    Button("Save schedule"){save()}.disabled(stale)
                } message:{
                    if edit.original==nil {Text(route)}
                    else {
                        Text(desk.book.region.label(scope)+" "+route+" "+desk.book.region.label("A disconnected device may still ring at its old time."))
                    }
                }
        }
    }
    private var repeatDays:some View {
        Section("Repeat") {
            Picker("Days",selection:Binding(get:{!spec.weekdays.isEmpty},set:{on in
                spec.weekdays=on ? [1,2,3,4,5]:[]
                if !on {spec.count=nil;spec.until=nil}
            })){
                Text("Once").tag(false);Text("Weekly").tag(true)
            }
            if !spec.weekdays.isEmpty {
                DisclosureGroup("Weekdays · \(spec.weekdays.count)") {
                    ForEach(1...7,id:\.self){day in
                        Toggle(Calendar.current.weekdaySymbols[day%7],isOn:Binding(get:{spec.weekdays.contains(day)},set:{on in
                            if !on && spec.weekdays.count==1 {return}
                            spec.weekdays.removeAll{$0==day}
                            if on {spec.weekdays.append(day)}
                        }))
                    }
                }
                Picker("Ends",selection:Binding(get:{spec.count != nil ? 1:spec.until != nil ? 2:0},set:{choice in
                    spec.count=choice==1 ? 5:nil
                    spec.until=choice==2 ? Calendar.civil.move(spec.day,by:30):nil
                })){
                    Text("Never").tag(0);Text("After a count").tag(1);Text("On a date").tag(2)
                }
                if let n=spec.count {Stepper("\(n) times",value:Binding(get:{n},set:{spec.count=$0}),in:1...3650)}
                if let until=spec.until {
                    DatePicker("Last date",selection:Binding(get:{Calendar.civil.fromDay(until) ?? Date()},
                        set:{spec.until=Calendar.civil.dayKey($0)}),displayedComponents:.date).environment(\.timeZone,.gmt)
                }
            }
        }
    }
}
