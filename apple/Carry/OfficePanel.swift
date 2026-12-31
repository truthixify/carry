import SwiftUI

@MainActor @Observable
final class OfficeScreen {
    let desk:Desk
    let owner:String
    let device:String?
    var location:OfficeLocation
    var rooms:[OfficeRoom]?
    var studio:OfficeRoom?
    var visitor:VisitorPage?
    var selected:String?
    var draft:OfficeDraft?
    var readAt=Date.distantPast
    var since=ProcessInfo.processInfo.systemUptime
    var serverNow:Date {readAt.addingTimeInterval(max(0,ProcessInfo.processInfo.systemUptime-since))}
    var fresh:Bool {ProcessInfo.processInfo.systemUptime-since<16}
    var working=false
    var checking=false
    var failed=false
    private var ticket=UUID()
    init(_ desk:Desk){
        self.desk=desk;owner=desk.book.owner;device=desk.account?.device;location=desk.officeTarget
        if case let .locate(group,_,_)=location {selected=group}
    }
    var valid:Bool {
        owner==desk.account?.owner && device==desk.account?.device && desk.session?.owner==owner &&
        desk.session?.expired==false && !desk.locked && desk.panel == .office
    }
    func clear() {
        ticket=UUID();rooms=nil;studio=nil;visitor=nil
        working=false;checking=false
    }
    func go(_ new:OfficeLocation) {
        guard !working,valid else {return}
        clear();selected=nil;failed=false;location=new
        Task {await load()}
    }
    func load() async {
        guard !working,!checking,valid else {return}
        _=await run(location.fetch)
    }
    @discardableResult func run(_ command:SectionBlock) async->Bool {
        guard !working,valid else {return false}
        let mine=UUID(),write=command["operation"] != nil
        ticket=mine;working=write;checking=true
        defer {if ticket==mine {working=false;checking=false}}
        let page=await desk.officeCommand(command)
        guard valid,ticket==mine,!Task.isCancelled else {return false}
        guard let page else {
            // Never leave visitor content on screen after access becomes uncertain.
            visitor=nil;failed=true
            if !write {rooms=nil;studio=nil}
            return false
        }
        failed=false
        if case let .locate(_,_,space)=location,page.studio?.space != space {
            clear();failed=true;return false
        }
        readAt=page.at.asDate;since=ProcessInfo.processInfo.systemUptime
        rooms=page.rooms;visitor=page.visit;studio=page.studio
        if let room=studio {
            location = .room(room.id)
            if room.state=="revoked" {selected=nil}
        }
        return true
    }
}

struct OfficePanel:View {
    @Bindable var desk:Desk
    @State private var screen:OfficeScreen
    @Environment(\.scenePhase) private var phase
    @State private var link=""
    @State private var discard:OfficeDraft?
    init(desk:Desk) {self.desk=desk;_screen=State(initialValue:OfficeScreen(desk))}
    var body:some View {
        Form {
            if !desk.message.isEmpty || !desk.stored {Notice(desk:desk)}
            if screen.working {ProgressView("Confirming the change…")}
            if screen.valid,phase == .active {
                if screen.location != .index {
                    Button("All office hours",systemImage:"chevron.left"){screen.go(.index)}.disabled(screen.working)
                }
                if screen.failed {
                    Section {
                        Text(screen.location.code==nil ? "Check access before making changes.":"This link needs a fresh check. Your saved question stays here.")
                        Button("Check again"){Task {await screen.load()}}
                        if let code=screen.location.code {savedVisitor(code)}
                    }
                }
                if screen.location == .index {index}
                else if let page=screen.visitor {VisitorView(screen:screen,page:page).id(page.code)}
                else if let room=screen.studio {OfficeStudioView(screen:screen,room:room).id(room.id)}
                else if !screen.failed {ProgressView("Checking office hours…")}
            }
        }
        .task(id:phase) {
            guard phase == .active else {screen.clear();return}
            await screen.load()
            while !Task.isCancelled,screen.valid {
                do {try await Task.sleep(for:.seconds(screen.location.code==nil ? 18:7))} catch {return}
                guard !Task.isCancelled,screen.valid else {return}
                if screen.draft==nil && !screen.failed {await screen.load()}
            }
        }
        .onDisappear {screen.clear()}
        .refreshable {await screen.load()}
        .sheet(item:$screen.draft){draft in OfficePublisher(screen:screen,draft:draft)}
    }
    @ViewBuilder private var index:some View {
        Section {
            TextField("Office hours link",text:$link).textInputAutocapitalization(.never).autocorrectionDisabled().keyboardType(.URL)
            Button("Open as a visitor",systemImage:"arrow.up.forward.app"){
                guard let url=URL(string:link.trimmingCharacters(in:.whitespacesAndNewlines)),let address=OfficeLink(url) else {
                    desk.message="Paste a Carry office hours link for this app.";return
                }
                link="";screen.go(.visit(address.code))
            }.disabled(link.isEmpty)
        } header:{Text("Visiting")} footer:{Text("Questions and replies stay in Carry. Each visitor sees their own conversations.")}
        Section {
            if let space=desk.officeSpace ?? desk.account?.spaces.first?.id {
                Button("New publication",systemImage:"plus") {
                    screen.draft=OfficeDraft(owner:screen.owner,space:space)
                }
            } else {Text("Create a saved project to publish office hours.")}
            let drafts=desk.book.office.publications.filter{d in d.owner==screen.owner && desk.account?.spaces.contains(where:{$0.id==d.space})==true}
            ForEach(drafts){d in
                VStack(alignment:.leading,spacing:10) {
                    Text(d.value.title.isEmpty ? "Untitled draft":d.value.title).font(.headline)
                    HStack {
                        Button("Continue draft"){screen.draft=d}
                        Spacer()
                        Button("Discard",role:.destructive){discard=d}
                    }.buttonStyle(.borderless)
                }
            }
        } header:{Text("On this device")} footer:{Text("Only the facts you preview and publish appear to visitors. Private project notes stay separate.")}
        .confirmationDialog("Delete this unpublished draft?",isPresented:Binding(get:{discard != nil},set:{if !$0 {discard=nil}}),presenting:discard){d in
            Button("Discard draft",role:.destructive){desk.changeBook{$0.office.publications.removeAll{$0.id==d.id}}}
        }
        if let rooms=screen.rooms {
            if !rooms.isEmpty {
                Section("Your publications") {
                    ForEach(rooms){r in
                        Button{screen.go(.room(r.id))}label:{
                            VStack(alignment:.leading,spacing:4) {
                                Text(r.title).font(.headline)
                                Text((desk.account?.spaces.first{$0.id==r.space}?.title ?? "")+" · "+r.state.capitalized)
                                Text("\(r.open) groups to review · "+r.expires.asDate.formatted()).font(.footnote)
                            }
                        }
                    }
                }
            }
        } else if screen.checking {ProgressView("Checking your publications…")}
    }
    @ViewBuilder private func savedVisitor(_ code:String)->some View {
        if let d=desk.book.office.questions.first(where:{$0.id==VisitorDraft.key(screen.owner,code)}) {
            Text("Your unsent words").font(.headline)
            Text(d.question).textSelection(.enabled)
            Button("Remove this draft",role:.destructive){desk.changeBook{$0.office.questions.removeAll{$0.id==d.id}}}
        }
    }
}
