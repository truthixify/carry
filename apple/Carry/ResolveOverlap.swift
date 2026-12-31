import SwiftUI

struct ResolveOverlap:View {
    @Bindable var desk:Desk
    let openings:AgendaOpenings
    let moved:(Date)->Void
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var phase
    @State private var choice:WorkSlot?
    @State private var issue=""
    private var zone:TimeZone {openings.zone}
    private var item:AgendaOccurrence {openings.item}
    private var current:Bool {
        !desk.locked && desk.session?.expired != true && openings.current(in:desk.book)
    }
    private func time(_ range:WorkSlot)->String {
        let region=desk.book.region
        let day=region.date(range.start,in:zone,weekday:true)
        let format=Date.FormatStyle.dateTime.hour().minute()
        func clock(_ point:Date)->String {
            let label=point.agendaText(format,in:zone,locale:region.locale)
            guard AgendaStamp(point,zone:zone).ambiguous else {return label}
            let offset=zone.secondsFromGMT(for:point)/60
            return label+String(format:" UTC%+03d:%02d",offset/60,abs(offset)%60)
        }
        let last=Calendar.agenda(zone).isDate(range.start,inSameDayAs:range.end)
            ? "" : region.date(range.end,in:zone,weekday:true)+" · "
        return day+" · "+clock(range.start)+" – "+last+clock(range.end)
    }

    var body:some View {
        NavigationStack {
            Group {
                if current && phase == .active {review}
                else if phase != .active {PrivacyCover()}
                else {ContentUnavailableView("This time has changed. Reopen the calendar to check it.",systemImage:"calendar.badge.exclamationmark")}
            }
            .navigationTitle("Resolve overlap")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement:.cancellationAction) {
                    Button("Cancel"){dismiss()}.keyboardShortcut(.cancelAction)
                }
                ToolbarItem(placement:.confirmationAction) {
                    Button("Move this date"){apply()}.keyboardShortcut(.defaultAction)
                        .disabled(choice==nil || !current || !desk.stored || desk.busy || phase != .active)
                }
            }
            .alert("Check this entry",isPresented:Binding(get:{!issue.isEmpty},set:{if !$0 {issue=""}})){
                Button("OK",role:.cancel){}
            } message:{Text(issue)}
        }
    }
    private var review:some View {
        List {
            Section("Current time") {
                Text(item.value.title).font(.headline)
                Text(time(WorkSlot(item.when,item.end))).font(.callout)
                if let due=item.value.due {
                    LabeledContent("Deadline",value:due.display(in:zone))
                }
            }
            Section("Time overlap") {
                ForEach(openings.conflicts) {event in
                    VStack(alignment:.leading,spacing:4) {
                        Text(event.value.title)
                        Text(event.clock(in:zone,locale:desk.book.region.locale)).font(.subheadline).foregroundStyle(.secondary)
                    }.accessibilityElement(children:.combine)
                }
                if openings.busy {Label("Busy time",systemImage:"lock")}
            }
            Section {
                if openings.needsWork {Text("Finish the prerequisite work first.")}
                else if openings.choices.isEmpty {Text("No full opening in your study hours over the next seven days. Check your deadline or edit the entry.")}
                ForEach(openings.choices.indices,id:\.self) {index in
                    let slot=openings.choices[index]
                    Button {choice=slot} label:{
                        HStack {
                            Text(time(slot)).multilineTextAlignment(.leading)
                            Spacer()
                            Image(systemName:slot==choice ? "checkmark.circle.fill":"circle")
                        }.frame(minHeight:44).contentShape(Rectangle())
                    }
                    .accessibilityLabel(time(slot))
                    .accessibilityIdentifier("calendar.opening."+String(index))
                    .accessibilityAddTraits(slot==choice ? .isSelected:[])
                    .keyboardShortcut(KeyEquivalent(Character(String(index+1))),modifiers:.command)
                }
            } header:{Text("Available times")} footer:{
                if !openings.choices.isEmpty {
                    VStack(alignment:.leading,spacing:4) {
                        Text("Only this date will move. Duration and deadline stay the same.")
                        if !item.value.reminders.isEmpty {
                            if item.value.due != nil {Text("Reminders stay tied to the deadline.")}
                            else {Text("Reminders move with the new start.")}
                        }
                        Text(zone.identifier)
                    }
                }
            }
        }
        .scrollContentBackground(.hidden).background(Color.shelf)
    }

    private func apply() {
        guard current,phase == .active,!desk.busy,let choice else {return}
        guard desk.changeAgenda({book in try openings.apply(choice,to:&book)}) else {
            issue=desk.message.isEmpty ? String(localized:"This time has changed. Reopen the calendar to check it."):desk.message
            return
        }
        moved(choice.start)
        dismiss()
        if desk.session != nil {Task {await desk.refresh(quiet:true)}}
    }
}
