import SwiftUI

struct SearchLocation:View {
    @Bindable var desk:Desk
    @State var local:Bool

    var body:some View {
        if !desk.locked {
            if desk.account != nil {
                Section {
                    Picker("Search location",selection:$local) {
                        Text("Workspace").tag(false)
                        Text("This device").tag(true)
                    }.pickerStyle(.segmented).accessibilityIdentifier("search.location")
                }
            }
            // Keep the text fields independent. A device-only query must
            // never become a server request on reconnect or when switching.
            if local || desk.account==nil {DeviceSearchView(desk:desk)}
            else if let account=desk.account {WorkspaceSearch(desk:desk,account:account)}
        }
    }
}

private struct DeviceSearchView:View {
    @Bindable var desk:Desk
    @Environment(\.scenePhase) private var phase
    @State private var filter=DeviceSearch.Filter()
    @State private var after=false
    @State private var before=false
    @State private var first=Date()
    @State private var last=Date()
    @State private var index:DeviceSearch?
    @State private var shown:ResultPage?
    @State private var failed=false
    @State private var expired=false
    @State private var refresh=0

    private struct Key:Equatable {
        let stamp:DeviceSearch.Stamp
        let filter:DeviceSearch.Filter
        let active:Bool
        let refresh:Int
    }
    private struct ResultPage {
        let key:Key
        let value:DeviceSearch.Page
    }
    private var region:AccountPreferences {desk.book.region}
    private var input:DeviceSearch.Filter {
        var request=filter
        let calendar=region.calendar
        request.from=after ? calendar.startOfDay(for:first).alertMS:nil
        request.until=before ? calendar.date(byAdding:.day,value:1,to:calendar.startOfDay(for:last))?.alertMS:nil
        return request
    }
    private var badDates:Bool {
        if let from=input.from,let until=input.until {return from>=until}
        return false
    }
    private var deadline:Int64? {
        [desk.session?.expiresAt,desk.account?.offlineUntil].compactMap{$0}.min()
    }
    private var eligible:Bool {
        guard !desk.locked,phase == .active,!expired else {return false}
        if let session=desk.session {
            return session.owner==desk.account?.owner && !session.expired && (desk.account?.offlineUntil ?? 0)>Date().alertMS
        }
        return desk.account==nil
    }
    private var key:Key {
        Key(stamp:DeviceSearch.Stamp(desk.book),filter:input,active:eligible,refresh:refresh)
    }

    var body:some View {
        Group {
            if !eligible {
                Text("Reconnect to renew access before searching this workspace.")
            } else {
                fields
                if badDates {Text("Choose an end date on or after the start date.")}
                else if filter.query.utf16.count>240 {Text("Use up to 240 characters.")}
                else if failed {
                    Text("This search changed. Try again with the latest saved work.")
                    Button("Refresh results"){refresh+=1}
                } else if let shown,shown.key==key {
                    results(shown)
                } else {ProgressView("Searching this device…")}
            }
        }
        .task(id:deadline) {
            expired=false
            guard let deadline else {return}
            let delay=deadline.asDate.timeIntervalSinceNow
            if delay>0 {do {try await Task.sleep(for:.seconds(delay))}catch{return}}
            guard !Task.isCancelled else {return}
            expired=true;shown=nil;index=nil
        }
        .onChange(of:input) {old,new in
            if old.offset==new.offset {filter.offset=0}
        }
        .task(id:key) {await find(key)}
    }
    private var fields:some View {
        Section {
            TextField("Find on this device",text:$filter.query)
                .textInputAutocapitalization(.never).autocorrectionDisabled()
                .submitLabel(.search).accessibilityIdentifier("device-search.query")
            if let account=desk.account {
                Picker("Type",selection:$filter.kind) {
                    ForEach(DeviceSearch.Kind.allCases) {kind in Text(LocalizedStringKey(kind.rawValue)).tag(kind)}
                }
                Picker("Project",selection:$filter.project) {
                    Text("All active projects").tag(String?.none)
                    ForEach(account.spaces) {project in
                        Text(project.display(in:account.spaces)).tag(Optional(project.id))
                    }
                }
            }
            DisclosureGroup("Dates") {
                Toggle("From date",isOn:$after)
                if after {DatePicker("From",selection:$first,displayedComponents:.date)}
                Toggle("Through date",isOn:$before)
                if before {DatePicker("Through",selection:$last,displayedComponents:.date)}
            }
        } footer:{
            if desk.account==nil {
                Text("Only drafts on this device are searched. Your query stays here.")
            } else {
                Text("Search active projects, tasks, notes and unsent drafts on this device. Draft text takes priority. Use Workspace for files, transcripts, feedback and archives.")
            }
        }
    }
    private func results(_ page:ResultPage)->some View {
        Section("On this device") {
            if page.value.hits.isEmpty {Text("No matching items in this search.")}
            ForEach(page.value.hits) {hit in
                switch hit.destination {
                case .draft,.note:
                    Button {open(hit,with:page.key)} label:{row(hit)}
                        .accessibilityIdentifier("device-search.open")
                case .task(let id):
                    if let space=desk.account?.spaces.first(where:{$0.id==hit.space}),
                       let item=space.details.tasks.first(where:{$0.id==id}) {
                        NavigationLink {
                            if eligible && page.key.stamp==key.stamp {
                                TaskEditor(desk:desk,space:space,original:item)
                            } else {Text("This task has changed. Refresh your search.")}
                        } label:{row(hit)}
                    }
                case .project:
                    NavigationLink {
                        if eligible && page.key.stamp==key.stamp {ProjectScreen(desk:desk,id:hit.space)}
                        else {Text("This project has changed. Refresh your search.")}
                    } label:{row(hit)}
                }
            }
            if filter.offset>0 {Button("Previous results"){filter.offset=max(0,filter.offset-DeviceSearch.size)}}
            if page.value.more {Button("More results"){filter.offset+=DeviceSearch.size}}
        }
    }
    private func row(_ hit:DeviceSearch.Hit)->some View {
        let name=desk.account.flatMap{account in
            account.spaces.first(where:{$0.id==hit.space})?.display(in:account.spaces)
        } ?? (hit.project.isEmpty ? nil:hit.project)
        return VStack(alignment:.leading,spacing:5) {
            Text([name,region.label(hit.kind.rawValue),hit.at.map{region.date($0.asDate)}].compactMap{$0}.joined(separator:" · "))
                .font(.caption).foregroundStyle(.secondary)
            Text(hit.title.noteTitle).font(.headline)
            if let phrase=hit.phrase {CheckedPhrase(value:phrase).lineLimit(4)}
        }.foregroundStyle(.primary)
    }
    private func find(_ requested:Key)async {
        shown=nil;failed=false
        guard requested.active else {index=nil;return}
        guard requested.filter.query.utf16.count<=240,!badDates else {return}
        let snapshot=desk.book
        let existing=index?.stamp==requested.stamp ? index:nil
        if existing==nil {index=nil}
        do {
            if !requested.filter.query.isEmpty {try await Task.sleep(for:.milliseconds(120))}
            let work=Task.detached(priority:.userInitiated) {()throws ->(DeviceSearch,DeviceSearch.Page) in
                let ready=try existing ?? DeviceSearch(snapshot)
                return (ready,try ready.find(requested.filter))
            }
            let result=try await withTaskCancellationHandler(operation:{try await work.value},onCancel:{work.cancel()})
            guard !Task.isCancelled,key==requested else {return}
            index=result.0
            shown=ResultPage(key:requested,value:result.1)
        } catch {if !Task.isCancelled && key==requested {failed=true}}
    }
    private func open(_ hit:DeviceSearch.Hit,with requested:Key){
        guard desk.stored,key==requested,eligible else {failed=true;return}
        do {
            try desk.openDeviceMatch(hit,stamp:requested.stamp)
        } catch {failed=true}
    }
}
