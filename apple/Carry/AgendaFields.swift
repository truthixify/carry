import SwiftUI

struct AgendaZonePicker:View {
    @Environment(\.locale) private var locale
    @Binding var selection:TimeZone
    @State private var query=""
    @Environment(\.dismiss) private var dismiss
    private var zones:[String] {
        let ids=Set(TimeZone.knownTimeZoneIdentifiers+["UTC",TimeZone.current.identifier,selection.identifier])
        return ids.filter{query.isEmpty || $0.replacingOccurrences(of:"_",with:" ").localizedCaseInsensitiveContains(query)}.sorted()
    }
    var body:some View {
        List {
            Button("Device time · "+TimeZone.current.identifier){selection = .current;dismiss()}
            ForEach(zones,id:\.self) {id in
                if let zone=TimeZone(identifier:id) {
                    Button {
                        selection=zone
                        dismiss()
                    } label:{
                        HStack {
                            Text(id.replacingOccurrences(of:"_",with:" ")).foregroundStyle(.primary)
                            Spacer()
                            if zone==selection {Image(systemName:"checkmark").accessibilityLabel("Selected")}
                            Text(Date.now.agendaText(.dateTime.hour().minute(),in:zone,locale:locale)).font(.caption).foregroundStyle(.secondary)
                        }.contentShape(Rectangle())
                    }
                }
            }
        }.searchable(text:$query,prompt:"City or region").navigationTitle("Time zone")
    }
}

struct AgendaTimeField:View {
    let label:String
    @Binding var stamp:AgendaStamp
    let display:TimeZone

    private var zone:TimeZone {stamp.timeZone ?? display}
    private var clock:Binding<Date> {
        Binding(get:{stamp.instant(adjustGap:true) ?? Date()},set:{stamp=AgendaStamp($0,zone:zone,allDay:stamp.minute==nil)})
    }
    var body:some View {
        Group {
            Toggle("All day",isOn:Binding(get:{stamp.minute==nil},set:{stamp.minute=$0 ? nil:540;stamp.late=nil}))
                .accessibilityLabel(label+" all day")
            DatePicker(label,selection:clock,displayedComponents:stamp.minute==nil ? [.date]:[.date,.hourAndMinute])
                .environment(\.timeZone,zone).environment(\.calendar,Calendar.agenda(zone))
            NavigationLink {
                AgendaZonePicker(selection:Binding(get:{zone},set:{stamp.zone=$0.identifier;stamp.late=nil}))
            } label:{LabeledContent("Time zone",value:stamp.zone)}
            .accessibilityLabel(label+" time zone, "+stamp.zone)
            if stamp.ambiguous {
                Picker("This time occurs twice",selection:Binding(get:{stamp.late==true},set:{stamp.late=$0})) {
                    Text("Earlier").tag(false)
                    Text("Later").tag(true)
                }
            }
            if zone != display && stamp.minute != nil {
                Text(stamp.display(in:display)+" in "+display.identifier).font(.footnote).foregroundStyle(.secondary)
            }
        }
    }
}

struct AgendaRepeatField:View {
    @Binding var rule:AgendaRule
    @Binding var anchor:AgendaStamp

    var body:some View {
        Picker("Frequency",selection:$rule.frequency) {
            ForEach(AgendaRule.Frequency.allCases,id:\.self){frequency in
                Text(frequency.rawValue.capitalized).tag(frequency)
            }
        }
        .onChange(of:rule.frequency) {
            rule.weekdays=[]
            rule.monthEnd=nil
        }
        Stepper("Every \(rule.interval) "+period, value:$rule.interval,in:1...100)
        if rule.frequency == .weekly,let date=Calendar.civil.fromDay(anchor.day) {
            let weekday=Calendar.civil.isoWeekday(date)
            NavigationLink {
                List {
                    ForEach(1...7,id:\.self) {day in
                        let included=day==weekday || rule.weekdays.contains(day)
                        Button {
                            if included {rule.weekdays.removeAll{$0==day}}
                            else {rule.weekdays=Array(Set(rule.weekdays+[weekday,day])).sorted()}
                        } label:{
                            HStack {
                                Text(Calendar.current.weekdaySymbols[day%7])
                                Spacer()
                                if included {Image(systemName:"checkmark")}
                            }
                        }.disabled(day==weekday).accessibilityValue(included ? "Included":"Off")
                    }
                }.navigationTitle("Repeat on")
            } label:{
                let days=Set(rule.weekdays+[weekday]).sorted()
                LabeledContent("Repeat on",value:days.map{Calendar.current.shortWeekdaySymbols[$0%7]}.joined(separator:", "))
            }
            .onChange(of:anchor.day) {
                if !rule.weekdays.isEmpty,let first=Calendar.civil.fromDay(anchor.day) {
                    rule.weekdays=Array(Set(rule.weekdays+[Calendar.civil.isoWeekday(first)])).sorted()
                }
            }
        }
        if rule.frequency == .monthly {
            Toggle("Last day of each month",isOn:Binding(get:{rule.monthEnd==true},set:{enabled in
                rule.monthEnd=enabled
                if enabled,let start=Calendar.civil.fromDay(anchor.day) {anchor.day=Calendar.civil.dayKey(Calendar.civil.monthEnd(start))}
            }))
        }
        Picker("Ends",selection:Binding<Int>(get:{rule.until != nil ? 2:(rule.count != nil ? 1:0)},set:{choice in
            rule.count=choice==1 ? 8:nil
            rule.until=choice==2 ? Calendar.civil.move(anchor.day,by:90):nil
        })) {
            Text("Never").tag(0);Text("After").tag(1);Text("On date").tag(2)
        }
        if let count=Binding($rule.count) {
            Stepper("\(count.wrappedValue) dates",value:count,in:1...10000)
        } else if let until=Binding($rule.until) {
            DatePicker("Last day",selection:Binding(get:{Calendar.civil.fromDay(until.wrappedValue) ?? Date()},
                set:{until.wrappedValue=Calendar.civil.dayKey($0)}),displayedComponents:.date)
                .environment(\.timeZone,.gmt).environment(\.calendar,Calendar.civil)
        }
        if let first=Calendar.civil.fromDay(anchor.day) {
            let dates=(0..<4).compactMap{rule.date(from:first,index:$0)}
            Text("First dates · "+dates.map{$0.agendaText(.dateTime.day().month(.abbreviated),in:.gmt)}.joined(separator:", "))
                .font(.footnote).foregroundStyle(.secondary)
        }
    }
    private var period:String {
        let unit:String
        switch rule.frequency {
        case .daily: unit="day"
        case .weekly:unit="week"
        case .monthly:unit="month"
        case .yearly:unit="year"
        }
        return rule.interval==1 ? unit:unit+"s"
    }
}

struct AgendaMinutes:View {
    let title:String
    @Binding var value:Int
    var maximum=10080
    var body:some View {
        HStack {
            Text(title)
            Spacer(minLength:4)
            TextField(title,value:$value,format:.number.grouping(.never)).keyboardType(.numberPad)
                .multilineTextAlignment(.trailing).frame(minWidth:45,maxWidth:70)
            Text("min").foregroundStyle(.secondary)
            Stepper(title,value:$value,in:1...maximum,step:5).labelsHidden()
                .accessibilityValue("\(value) minutes")
        }
    }
}
