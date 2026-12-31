import SwiftUI
import UniformTypeIdentifiers

private struct CalendarDocument:FileDocument {
    static let type=UTType(filenameExtension:"ics") ?? UTType(importedAs:"com.apple.ical.ics")
    static var readableContentTypes:[UTType] {[type]}
    let data:Data
    init(_ data:Data){self.data=data}
    init(configuration:ReadConfiguration)throws {
        guard let data=configuration.file.regularFileContents else {throw ICalendar.Issue("Choose a calendar file.")}
        self.data=data
    }
    func fileWrapper(configuration:WriteConfiguration)throws->FileWrapper {FileWrapper(regularFileWithContents:data)}
}

struct AgendaFiles:View {
    @Bindable var desk:Desk
    let selection:AgendaSelection
    @State private var exportMode=false
    @State private var choosing=false
    @State private var writing=false
    @State private var loading=false
    @State private var name=""
    @State private var location=""
    @State private var zone:TimeZone
    @State private var allowFloating=false
    @State private var space:String
    @State private var bytes:Data?
    @State private var file:ICalendar.File?
    @State private var review:ICalendar.Review?
    @State private var selected=Set<String>()
    @State private var reopening=Set<String>()
    @State private var exporting=Set<String>()
    @State private var titles=ICalendar.Titles.busy
    @State private var first:Date
    @State private var last:Date
    @State private var document:CalendarDocument?
    @State private var message=""
    @State private var confirm=false
    init(desk:Desk,selection:AgendaSelection) {
        self.desk=desk;self.selection=selection
        _zone=State(initialValue:selection.zone)
        _space=State(initialValue:selection.project ?? desk.space?.id ?? desk.account?.spaces.first?.id ?? AgendaStore.local)
        _first=State(initialValue:selection.range.start)
        _last=State(initialValue:selection.range.end.addingTimeInterval(-1))
    }
    var body:some View {
        Form {
            Section {
                Picker("Exchange",selection:$exportMode) {
                    Text("Import").tag(false)
                    Text("Export").tag(true)
                }.pickerStyle(.segmented)
            } footer:{
                Text("Files are one-time copies. Choose a revised file to check for changes. Carry has no ongoing connection to other calendars.")
            }
            if !message.isEmpty {Section {Text(message).accessibilityIdentifier("Calendar file result")}}
            if exportMode {outgoing} else {incoming}
        }.navigationTitle("Calendar files")
            .navigationBarTitleDisplayMode(.inline).scrollDismissesKeyboard(.interactively)
            .onChange(of:exportMode){message=""}
            .onChange(of:desk.book.owner){clearFiles()}
            .onChange(of:desk.account?.device){clearFiles()}
            .fileImporter(isPresented:$choosing,allowedContentTypes:[CalendarDocument.type]) {result in
                do {load(try result.get())} catch {message="Couldn’t read this file. Choose a downloaded calendar in Files."}
            }
            .fileExporter(isPresented:$writing,document:document,contentType:CalendarDocument.type,defaultFilename:"Schedule.ics") {answer in
                document=nil
                switch answer {
                case .success:message="Saved the selected schedule."
                case .failure:message="Couldn’t save this calendar. Try another location."
                }
            }
            .confirmationDialog("Apply selected calendar changes?",isPresented:$confirm,titleVisibility:.visible){
                Button("Apply \(selected.count) selected"){apply()}
            } message:{
                if reopening.isEmpty {
                    Text("Only the selected entries will change. A cancellation or missing series you selected will leave the schedule. Review individual dates and reminders first.")
                } else {
                    Text("Reopen the selected dates with their saved reminders? Other skipped and cancelled dates stay off the schedule.")
                }
            }
    }

    @ViewBuilder private var incoming:some View {
        Section {
            Button("Choose a calendar file",systemImage:"doc.badge.plus"){choosing=true}.disabled(loading)
            if loading {ProgressView("Checking calendar")}
            if let file {
                LabeledContent("File",value:location).privacySensitive()
                TextField("Calendar name",text:Binding(get:{name},set:{name=$0;reset()}))
                if let account=desk.account {
                    Picker("Save in",selection:$space){
                        ForEach(account.spaces){space in Text(space.title).tag(space.id)}
                    }.onChange(of:space){reset()}
                }
                NavigationLink {AgendaZonePicker(selection:$zone)} label:{LabeledContent("Time zone",value:zone.identifier)}
                    .onChange(of:zone){reparse()}
                if file.requiresZone || allowFloating {
                    Toggle("Use this zone for unspecified times and the first repeated hour",isOn:Binding(get:{allowFloating},set:{allowFloating=$0;reparse()}))
                }
                Button("Review dates"){preview()}
            }
        } footer:{
            Text("Use the same calendar name and space for revisions. Event times and titles are private. Attachments, links, attendee lists and alerts from the file stay out.")
        }
        if let review {
            if !review.notices.isEmpty {
                Section("Check the file") {
                    ForEach(review.notices.indices,id:\.self){i in Text(desk.book.region.label(review.notices[i])).font(.footnote)}
                }
            }
            Section {
                ForEach(review.entries){change in
                    Button {
                        toggle(change.id,in:&selected)
                        if !selected.contains(change.id) {reopening.subtract(change.returns.map(\.id))}
                    } label:{
                        HStack(alignment:.top,spacing:12){
                            Image(systemName:selected.contains(change.id) ? "checkmark.circle.fill":"circle")
                                .font(.title3)
                            VStack(alignment:.leading,spacing:5) {
                                Text(change.title).font(.headline)
                                Text(desk.book.region.label(change.confirmation)+" · "+String(change.id.prefix(8))).font(.caption.monospaced())
                                if !change.returns.isEmpty {
                                    Label("Some dates are still off the schedule.",systemImage:"calendar.badge.exclamationmark")
                                        .font(.footnote)
                                }
                                if !change.detail.isEmpty {Text(change.detail).font(.subheadline)}
                                if let prior=change.previous {
                                    Text("Last imported "+prior.imported.asDate.formatted()).font(.caption)
                                }
                                ForEach(change.notices.indices,id:\.self){i in
                                    Label(desk.book.region.label(change.notices[i]),systemImage:"exclamationmark.circle").font(.footnote)
                                }
                            }.foregroundStyle(.primary)
                        }.padding(.vertical,4)
                    }.disabled(change.commands.isEmpty)
                        .accessibilityIdentifier("calendar.import."+change.id)
                        .accessibilityValue(selected.contains(change.id) ? "Selected":"Not selected")
                        .privacySensitive()
                    if selected.contains(change.id),!change.returns.isEmpty {
                        CalendarReturnOptions(dates:change.returns,zone:zone,reopening:$reopening)
                    }
                }
            } header:{Text("\(review.entries.count) entries · \(selected.count) selected")}
            Button("Import selected changes"){confirm=true}
                .disabled(selected.isEmpty || !desk.stored || desk.locked || loading)
        }
        let sources=desk.book.events.compactMap{$0.segments.first?.value.source}
        if !sources.isEmpty {
            Section("Previous imports"){
                let grouped=Dictionary(grouping:sources,by:\.calendar)
                ForEach(grouped.keys.sorted(),id:\.self){source in
                    if let latest=grouped[source]?.max(by:{$0.imported<$1.imported}){
                        LabeledContent(source,value:latest.imported.asDate.formatted(date:.abbreviated,time:.shortened))
                    }
                }
            }.privacySensitive()
        }
    }

    private func toggle(_ key:String,in values:inout Set<String>) {
        if !values.insert(key).inserted {values.remove(key)}
    }
    private func reset(){review=nil;selected=[];reopening=[];confirm=false;message=""}
    private func clearFiles(){
        reset()
        file=nil;bytes=nil;location="";name="";document=nil
        choosing=false;writing=false;exporting=[]
        space=desk.space?.id ?? desk.account?.spaces.first?.id ?? AgendaStore.local
    }
    private func reparse(){
        reset()
        guard let bytes else {return}
        do {file=try ICalendar.File(data:bytes,zone:zone,allowFloating:allowFloating);preview()}
        catch {file=nil;message=error.localizedDescription}
    }
    private func load(_ url:URL) {
        loading=true;file=nil;bytes=nil;reset()
        let viewing=zone,owner=desk.book.owner,device=desk.account?.device
        Task {
            defer {loading=false}
            do {
                let value=try await Task.detached(priority:.userInitiated) {
                    let access=url.startAccessingSecurityScopedResource()
                    defer {if access {url.stopAccessingSecurityScopedResource()}}
                    let handle=try FileHandle(forReadingFrom:url)
                    defer {try? handle.close()}
                    let data=try handle.read(upToCount:2_000_001) ?? Data()
                    return (data,try ICalendar.File(data:data,zone:viewing))
                }.value
                guard desk.panel == .calendar,!desk.locked,owner==desk.book.owner,device==desk.account?.device else {return}
                allowFloating=false
                bytes=value.0;file=value.1;name=value.1.suggestedName;location=url.lastPathComponent
                preview()
            } catch {message=(error as? ICalendar.Issue)?.reason ?? "Couldn’t read this file. Download the calendar to Files first."}
        }
    }
    private func preview() {
        reset()
        guard let file else {return}
        do {review=try ICalendar.Review(file,name:name,space:space,book:desk.book,zone:zone)}
        catch {message=error.localizedDescription}
    }
    private func apply() {
        guard let review else {return}
        do {
            let commands=try review.accepted(selected,book:desk.book,reopening:reopening)
            guard desk.scheduleEntries(commands) else {message=desk.message;return}
            let count=selected.count
            reset();file=nil;bytes=nil
            message="Saved \(count) selected entries on this device."+(desk.session==nil ? "":" Check Calendar for sync progress.")
        } catch {message=error.localizedDescription}
    }
    private var interval:DateInterval? {
        let calendar=selection.calendar
        let start=calendar.startOfDay(for:first)
        guard let end=calendar.date(byAdding:.day,value:1,to:calendar.startOfDay(for:last)),
              end>start,end.timeIntervalSince(start)<=367*86400 else {return nil}
        return DateInterval(start:start,end:end)
    }
    @ViewBuilder private var outgoing:some View {
        Section("Choose dates") {
            DatePicker("First day",selection:$first,displayedComponents:.date)
            DatePicker("Last day",selection:$last,displayedComponents:.date)
            Picker("Titles",selection:$titles) {
                ForEach(ICalendar.Titles.allCases,id:\.self){choice in Text(choice.rawValue).tag(choice)}
            }
        }.environment(\.timeZone,selection.zone).environment(\.calendar,selection.calendar)
        if let interval {
            let items=desk.book.events.filter{series in
                (selection.project==nil || series.space==selection.project) &&
                series.occurrences(in:interval,zone:selection.zone).contains{$0.state == .open || $0.state == .done}
            }
            let visible=exporting.intersection(items.map(\.id))
            Section {
                ForEach(items){entry in
                    if let v=entry.segments.first?.value {
                        Toggle(isOn:Binding(get:{exporting.contains(entry.id)},set:{flag in
                            if flag {exporting.insert(entry.id)} else {exporting.remove(entry.id)}
                        })){
                            VStack(alignment:.leading) {
                                Text(v.title)
                                if v.private {Label("Private",systemImage:"lock").font(.caption)}
                                if entry.repeating {Text("Series · selected dates only").font(.footnote)}
                            }
                        }.privacySensitive()
                    }
                }
            } header:{Text("\(visible.count) series and entries selected")} footer:{
                Text("Only times and selected titles leave Carry. Goals, notes, links, attendees, reminder settings and attachments stay private.")
            }
            Button("Save schedule to Files"){
                do {
                    let export=ICalendar.Export(window:interval,zone:selection.zone,titles:titles)
                    document=CalendarDocument(try export.data(for:items,selected:visible))
                    writing=true
                } catch {message=error.localizedDescription}
            }.disabled(visible.isEmpty)
        } else {Text("Choose up to one year. The last day must follow or match the first day.")}
    }
}

private struct CalendarReturnOptions:View {
    let dates:[ICalendar.ReturnDate]
    let zone:TimeZone
    @Binding var reopening:Set<String>
    var body:some View {
        DisclosureGroup("Review skipped and cancelled dates") {
            Text("The new file lists these dates. Turn on only the ones you want back. Your history stays saved.")
                .font(.footnote).foregroundStyle(.secondary)
            ForEach(dates){date in
                Toggle(isOn:Binding(get:{reopening.contains(date.id)},set:{on in
                    if on {reopening.insert(date.id)} else {reopening.remove(date.id)}
                })) {
                    VStack(alignment:.leading,spacing:4) {
                        Text(date.item.state == .skipped ? "Reopen skipped date":"Reopen cancelled date")
                            .font(.headline)
                        Text(date.item.value.start.display(in:zone)+" · "+zone.identifier)
                            .font(.subheadline)
                        if date.item.value.start.minute != nil,
                           let originalZone=date.item.value.start.timeZone,originalZone != zone {
                            Text(date.item.value.start.display(in:originalZone)+" · "+originalZone.identifier)
                                .font(.footnote).foregroundStyle(.secondary)
                        }
                        if let original=date.item.progress?.original,original != date.item.value.start {
                            Text("Previously \(original.display(in:zone))").font(.footnote).foregroundStyle(.secondary)
                        }
                        if date.overlaps {
                            Label("Overlaps an existing commitment.",systemImage:"exclamationmark.triangle")
                                .font(.footnote)
                        }
                        ForEach(date.reminders,id:\.self){reminder in
                            Label(AgendaStamp(reminder,zone:zone).display(in:zone),systemImage:"bell").font(.footnote)
                        }
                    }.fixedSize(horizontal:false,vertical:true).padding(.vertical,4)
                }.accessibilityIdentifier("calendar.return."+date.id)
            }
        }.privacySensitive()
    }
}
