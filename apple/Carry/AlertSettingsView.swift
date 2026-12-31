import SwiftUI

struct AlertTimePicker:View {
    let label:String
    @Binding var value:Int
    var body:some View {
        DatePicker(label,selection:Binding(get:{
            Date(timeIntervalSince1970:Double(value*60))
        },set:{date in
            value=Calendar.civil.component(.hour,from:date)*60+Calendar.civil.component(.minute,from:date)
        }),displayedComponents:.hourAndMinute).environment(\.timeZone,.gmt)
    }
}
struct AlertZoneField:View {
    @Binding var zone:String
    var body:some View {
        NavigationLink {
            AgendaZonePicker(selection:Binding(get:{TimeZone(identifier:zone) ?? .current},set:{zone=$0.identifier}))
        } label:{LabeledContent("Time zone",value:zone)}
    }
}
struct AlertDevices:View {
    @Bindable var desk:Desk
    @Binding var selected:[String]
    var body:some View {
        if let account=desk.account {
            ForEach(account.devices.filter{["iPad","iPhone"].contains($0.label)}){device in
                Toggle(isOn:Binding(get:{selected.contains(device.id)},set:{on in
                    selected.removeAll{$0==device.id}
                    if on {selected.append(device.id)}
                })){
                    Text((device.id==account.device ? "This ":"")+device.label)
                    Text("Last seen "+device.seen.asDate.formatted(.relative(presentation:.named))).font(.footnote)
                }
            }
            if selected.contains(where:{id in !account.devices.contains{$0.id==id}}) {
                Button("Remove disconnected devices"){selected.removeAll{id in !account.devices.contains{$0.id==id}}}
            }
        } else {Text("This "+desk.label)}
    }
}

struct AlertSettingsView:View {
    @Bindable var desk:Desk
    @Environment(\.dismiss) private var dismiss
    @State private var settings:AlertPreferences
    @State private var ask=false
    @State private var saved=false
    @State private var revision:AlertPreferenceRevision
    init(desk:Desk) {
        self.desk=desk
        let current=desk.book.alerts
        var values=current.prefs
        if values.devices.isEmpty {values.devices=[desk.book.focusDevice]}
        _settings=State(initialValue:values)
        _revision=State(initialValue:AlertPreferenceRevision(desk.book))
    }
    private var stale:Bool {revision != AlertPreferenceRevision(desk.book)}
    private var missing:Set<String> {revision.unavailableProjects(settings,in:desk.book)}
    var body:some View {
        Form {
            Section {
                Toggle("Show inbox on Today",isOn:$settings.center)
                Toggle("Unread badge",isOn:$settings.badge)
                Toggle("Private previews",isOn:$settings.privatePreview)
                Toggle("Reminder sound",isOn:$settings.sound)
                Toggle("Use alarms for focus intervals",isOn:$settings.alarmTimer)
            } footer:{Text("Private previews show only that Carry has an update. Otherwise the category can appear. Device settings control sound, vibration and presentation. A focus alarm needs alarm permission.")}
            Section("Delivery by category") {
                ForEach(AlertFamily.allCases){family in
                    Picker(desk.book.region.label(family.title),selection:Binding(get:{settings.mode(family)},set:{settings.modes[family.rawValue]=$0})){
                        ForEach(AlertDelivery.allCases.filter{!($0 == .digest && [.wake,.focus].contains(family))},id:\.self) {mode in
                            Text(desk.book.region.label(mode.label)).tag(mode)
                        }
                    }.accessibilityIdentifier("delivery.mode."+family.id)
                }
            }
            Section {
                AlertDevices(desk:desk,selected:$settings.devices)
                Stepper("Default lead · \(settings.lead) min",value:$settings.lead,in:0...2880,step:5)
                Stepper("Snooze · \(settings.snooze) min",value:$settings.snooze,in:1...180)
            } header:{Text("Preferred devices")} footer:{Text("Choose additional devices deliberately. Alarms, briefs and timers use their own device choices. Existing calendar entries keep their saved leads.")}
            Section {
                AlertTimePicker(label:"Daily group",value:$settings.digest)
                Toggle("Follow device time",isOn:$settings.travels)
                if !settings.travels {AlertZoneField(zone:$settings.zone)}
                ForEach(1...7,id:\.self){day in quiet(day)}
            } header:{Text("Quiet hours")} footer:{Text("End before start means the quiet period crosses midnight. Routine items wait until quiet hours and active focus end. Expired prompts stay in history.")}
            if let account=desk.account {
                Section("Projects"){
                    ForEach(account.spaces){space in
                        Picker(space.title,selection:Binding(get:{settings.muted.contains(space.id) ? "Mute":settings.grouped.contains(space.id) ? "Group":"Default"},set:{v in
                            settings.muted.removeAll{$0==space.id}
                            settings.grouped.removeAll{$0==space.id}
                            if v=="Mute" {settings.muted.append(space.id)}
                            if v=="Group" {settings.grouped.append(space.id)}
                        })){ForEach(["Default","Group","Mute"],id:\.self){Text($0)}}
                    }
                }
            }
            Section {
                if stale {Text("Settings changed on another device. Reopen this page before saving.")}
                if !missing.isEmpty && !stale {
                    Text("Some project settings are no longer available.")
                    Button("Remove unavailable projects"){
                        let old=missing
                        settings.muted.removeAll{old.contains($0)}
                        settings.grouped.removeAll{old.contains($0)}
                    }
                }
                if settings.devices.isEmpty {Text("Select at least one device.")}
                if settings.devices.count>20 {Text("Choose up to 20 devices.")}
                Button("Review settings"){ask=true}
                    .disabled(!revision.canSave(settings,in:desk.book) || desk.locked || !desk.stored)
            } footer:{Text(desk.account==nil ? "These settings stay on this device.":"Account settings sync. Permissions apply to this device only.")}
        }.navigationTitle("Delivery preferences")
            .sheet(isPresented:$ask,onDismiss:{if saved {dismiss()}}) {
                ReviewAlertSettings(desk:desk,revision:revision,proposed:settings) {
                    guard desk.session?.expired != true,
                          let change=revision.change(settings,in:desk.book) else {return}
                    if desk.alertChange(change) {saved=true;ask=false}
                }
            }
    }
    @ViewBuilder private func quiet(_ day:Int)->some View {
        let name=Calendar.current.weekdaySymbols[day%7]
        let index=settings.quiet.firstIndex{$0.day==day}
        Toggle(name,isOn:Binding(get:{index != nil},set:{on in
            settings.quiet.removeAll{$0.day==day}
            if on {settings.quiet.append(QuietPeriod(day:day))}
        }))
        if index != nil {
            AlertTimePicker(label:"Start",value:minute(day,\.start))
            AlertTimePicker(label:"End",value:minute(day,\.end))
        }
    }
    private func minute(_ day:Int,_ field:WritableKeyPath<QuietPeriod,Int>)->Binding<Int> {
        Binding(get:{settings.quiet.first(where:{$0.day==day})?[keyPath:field] ?? 0},set:{n in
            if let i=settings.quiet.firstIndex(where:{$0.day==day}) {settings.quiet[i][keyPath:field]=n}
        })
    }
}

struct AlertDeviceView:View {
    @Bindable var desk:Desk
    @Environment(\.openURL) private var openURL
    @State private var enabling=false
    @State private var test=false
    @State private var alarm=false
    @State private var waiting=false
    private var device:DeviceAlertSettings {desk.book.alertJournal.settings}
    var body:some View {
        Form {
            if desk.files.window != nil {Text("Use the main Carry window to schedule alerts on this device.")}
            Section("Permissions on this "+desk.label){
                LabeledContent("Reminders",value:device.permission.label)
                LabeledContent("Alarms",value:device.alarmAccess.label)
                if device.permission.canSchedule {
                    LabeledContent("Sounds",value:device.sound ? "Available":"Off")
                    LabeledContent("Lock screen",value:device.visual ? "Available":"Limited")
                    LabeledContent("Badge",value:device.badge ? "Available":"Off")
                }
                Button("Open system settings"){
                    if let url=URL(string:UIApplication.openSettingsURLString){openURL(url)}
                }
            }
            permission(false)
            if device.notifications,device.permission.canSchedule {
                Section {
                    if device.sound,device.permission == .allowed,desk.book.alerts.prefs.sound {
                        Toggle("Play reminder sounds here",isOn:Binding(get:{device.muteHere != true},set:{on in
                            desk.changeBook{$0.alertJournal.settings.muteHere=on ? nil:true}
                        })).accessibilityIdentifier("delivery.local.sound")
                            .disabled(device.centerOnly==true)
                    }
                    if (device.visual && device.permission == .allowed) || device.centerOnly==true {
                        Toggle("Deliver quietly on this device",isOn:Binding(get:{device.centerOnly==true},set:{on in
                            desk.changeBook{$0.alertJournal.settings.centerOnly=on ? true:nil}
                        })).accessibilityIdentifier("delivery.local.quiet")
                    }
                    if device.centerOnly==true || device.permission == .quiet {
                        Text("Quiet reminders go to Notification Center without sound or a banner.")
                    }
                } header:{Text("Reminders here")} footer:{
                    Text("These choices apply to this device. Native alarms have separate controls. Remote changes take effect after registration updates.")
                }.disabled(desk.files.window != nil || waiting)
            }
            permission(true)
            PushControls(desk:desk)
            Section("Allowed on this device") {
                ForEach(AlertFamily.allCases){family in
                    Toggle(family.title,isOn:Binding(get:{!device.disabled.contains(family)},set:{on in
                        desk.changeBook{book in
                            if on {book.alertJournal.settings.disabled.remove(family)}
                            else {book.alertJournal.settings.disabled.insert(family)}
                        }
                    }))
                }
            }
            Section {
                Button("Check schedules now"){Task {await desk.reconcileDelivery()}}
                if let report=desk.book.alertJournal.report {
                    LabeledContent("Last check",value:report.checked.asDate.formatted())
                    TimelineView(.explicit(([Date()]+report.requests.map{$0.at.asDate}).sorted())){clock in
                        let pending=report.pending(at:clock.date)
                        Text("\(pending.count) requests confirmed on this device.")
                            .accessibilityIdentifier("Device request count")
                        if let next=pending.map(\.at).min() {LabeledContent("Next confirmed",value:next.asDate.formatted())}
                    }
                    if let gap=report.gap {LabeledContent("First gap",value:gap.asDate.formatted())}
                }
                if let warning=desk.book.alertJournal.warning {Text(warning)}
            } footer:{Text("Device acceptance does not confirm a banner or an audible alarm. Silence, system Focus, notification settings and power restrictions may affect delivery.")}
        }
        .navigationTitle("This "+desk.label)
        .task{await desk.reconcileDelivery()}
        .confirmationDialog(alarm ? "Allow native alarms?":"Allow local reminders?",isPresented:$enabling,titleVisibility:.visible){
            Button("Continue"){request()}
        } message:{
            Text(alarm ? "Use this device for wake alarms and focus cues you choose. Alarm access is separate from reminders.":"Schedule the reminders you choose, including when Carry is closed. Denying access keeps your plans in the app.")
        }
        .alert(alarm ? "Schedule a test alarm?":"Schedule a test reminder?",isPresented:$test){
            Button("Cancel",role:.cancel){}
            Button("Schedule in 20 seconds"){
                let at=Date().addingTimeInterval(20)
                desk.changeBook{draft in
                    var trials=(draft.alertJournal.trials ?? []).filter{$0.alarm != alarm && $0.at.addingTimeInterval(600)>Date()}
                    trials.append(DeliveryTrial(alarm:alarm,at:at));draft.alertJournal.trials=trials
                }
            }
        } message:{Text(alarm ? "This device may ring. Stop the alarm after testing.":"Check Notifications for the device result. Quiet hours and category settings still apply.")}
    }
    @ViewBuilder private func permission(_ native:Bool)->some View {
        let enabled=native ? device.alarms:device.notifications
        let status=native ? device.alarmAccess:device.permission
        Section {
            if enabled {
                if let test=desk.book.alertJournal.trials?.last(where:{$0.alarm==native && $0.at.addingTimeInterval(600)>Date()}) {
                    TimelineView(.explicit([Date(),test.at].sorted())){clock in
                        let state=desk.book.alertJournal.trialState(test,plan:AlertPlan(desk.book,now:clock.date))
                        Text(desk.book.region.label(state))
                            .accessibilityIdentifier(native ? "Alarm test result":"Reminder test result")
                    }
                    Button("Clear test"){
                        desk.changeBook{$0.alertJournal.trials?.removeAll{$0.alarm==test.alarm}}
                    }
                }
                Button(native ? "Turn off alarms here":"Turn off reminders here"){
                    desk.changeBook{draft in
                        draft.alertJournal.trials?.removeAll{$0.alarm==native}
                        if native {draft.alertJournal.settings.alarms=false} else {draft.alertJournal.settings.notifications=false}
                    }
                }
                if status.canSchedule {
                    Button(native ? "Test alarm":"Test reminder"){alarm=native;test=true}
                }
            } else if status == .undecided || status.canSchedule {
                Button(native ? "Allow alarms":"Allow reminders"){alarm=native;enabling=true}
            }
            if status == .denied || status == .unavailable {
                Text(native ? "Alarms are unavailable. Use Clock or choose a reminder instead.":"Reminders are off. Your inbox and calendar stay available.")
            }
        } header:{Text(native ? "Native alarms":"Local reminders")}
            .disabled(desk.files.window != nil || waiting)
    }
    private func request(){
        let owner=desk.book.owner,id=desk.book.focusDevice,askingForAlarm=alarm,original=device
        waiting=true
        Task {
            let updated=await DeviceDelivery.request(original,alarm:askingForAlarm)
            if !desk.locked,owner==desk.book.owner,id==desk.book.focusDevice {
                desk.changeBook{draft in
                    draft.alertJournal.settings.permission=updated.permission
                    draft.alertJournal.settings.alarmAccess=updated.alarmAccess
                    draft.alertJournal.settings.sound=updated.sound
                    draft.alertJournal.settings.visual=updated.visual
                    draft.alertJournal.settings.badge=updated.badge
                    if askingForAlarm {draft.alertJournal.settings.alarms=updated.alarms}
                    else {draft.alertJournal.settings.notifications=updated.notifications}
                }
            }
            waiting=false
        }
    }
}
