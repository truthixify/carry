import SwiftUI

struct PanelView: View {
    @Bindable var desk: Desk
    let panel: Panel
    @State private var name = ""
    var body: some View {
        NavigationStack {
            Group {
                if panel == .account,let pending=desk.entrance {
                    ConfirmSignIn(desk:desk,entrance:pending)
                } else if panel == .windowDrafts {CompareWindowDrafts(desk:desk)}
                else if panel == .calendar {CalendarDesk(desk:desk)}
                else if panel == .alerts {AlertCenterView(desk:desk)}
                else if panel == .lecture {LectureView(desk:desk)}
                else if panel == .practice {PracticeView(desk:desk)}
                else if panel == .tools {SwitchbookPanel(desk:desk)}
                else if panel == .paper {PaperPanel(desk:desk)}
                else if panel == .ask {AskPanel(desk:desk)}
                else if panel == .office {OfficePanel(desk:desk).id(desk.officeTarget)}
                else if panel == .memory {ProjectMemoryView(desk:desk)}
                else if panel == .voice {VoiceView(desk:desk)}
                else if panel == .spare {ShortWorkView(desk:desk)}
                else if panel == .sync {SyncView(desk:desk)}
                else if panel == .lastBar {LastBarView(desk:desk)}
                else if panel == .focus {FocusView(desk:desk)}
                else if panel == .study {StudyPaneView(desk:desk)}
                else if panel == .intake {IntakeForm(desk:desk)}
                else if panel == .portable,let account=desk.account {
                    PortablePanel(desk:desk,account:account,space:desk.space?.id,note:desk.book.current?.id)
                } else {
                    accountForm
                }
            }
            .navigationTitle(desk.book.region.label(title)).navigationBarTitleDisplayMode(.inline)
            .scrollContentBackground(.hidden).background(Color.shelf)
            .interactiveDismissDisabled(desk.busy || desk.entrance != nil)
            .toolbar {
                ToolbarItem(placement:.cancellationAction) {
                    Button("Close") {
                        if panel == .account {desk.cancelEntrance()}
                        desk.panel=nil
                        desk.history=[]
                    }.disabled(desk.busy)
                }
                if panel == .study,desk.book.canEdit {
                    ToolbarItem(placement:.primaryAction) {
                        Button("Focus note",systemImage:"text.cursor"){desk.focusDraft()}
                            .keyboardShortcut(WorkspaceKey.note.binding).disabled(!desk.stored || desk.busy)
                    }
                }
                if desk.busy { ToolbarItem(placement:.primaryAction) { ProgressView() } }
            }
        }
    }
    private var accountForm:some View {
            Form {
                if !desk.message.isEmpty || !desk.stored { Section { Notice(desk:desk) } }
                switch panel {
                case .shortcuts: KeyboardGuide(desk:desk)
                case .inspector: InspectorSections(desk:desk,beside:false)
                case .account:
                    if let account = desk.account {
                        Devices(desk:desk,account:account)
                    } else if desk.session==nil {
                        Section {
                            Button("Sign in"){desk.signIn()}.disabled(desk.busy || !desk.stored)
                        } footer:{Text("You can keep writing on this device without signing in.")}
                    } else {
                        Button("Refresh workspace"){Task {await desk.refresh()}}.disabled(desk.busy)
                    }
                case .study,.windowDrafts,.calendar,.focus,.spare,.alerts,.lastBar,.sync,.voice,.memory,.lecture,.practice,.office,.ask,.paper,.tools: EmptyView()
                case .intake: EmptyView()
                case .deviceSettings: DeviceSettingsView(desk:desk)
                case .localReview: LocalReviewView(desk:desk)
                case .portable: Text("Sign in to check transfers.")
                case .sessions:
                    if let a=desk.account,let p=desk.schedule {SessionPanel(desk:desk,account:a,policy:p)}
                case .clips:
                    if let account=desk.account {CapturePanel(desk:desk,account:account)}
                case .search:
                    SearchLocation(desk:desk,local:desk.session==nil || desk.offline).id(desk.book.owner)
                case .places: PlacesPanel(desk:desk)
                case .savePlace:
                    if let n=desk.book.current,desk.book.local==nil {SavePlaceForm(desk:desk,note:n)}
                    else {Text("Save your note before choosing a place.")}
                case .sharing,.feedback:
                    if let account=desk.account {
                        SharingPanel(desk:desk,account:account,feedback:panel == .feedback)
                    }
                case .decisions:
                    DecisionPanel(desk:desk)
                case .sources:
                    if let space=desk.space { SourceList(desk:desk,space:space) }
                case .projects:
                    if let account=desk.account { ProjectList(desk:desk,account:account) }
                case .archive:
                    ClosedList(desk:desk)
                case .filing:
                    if let space=desk.space,let note=desk.book.current { FilingPanel(desk:desk,space:space,note:note) }
                case .space:
                    Section("New space") {
                        TextField("Space name",text:$name)
                        Button("Create space") {
                            Task { await desk.perform(Call(action:"space",owner:desk.account?.owner,operation:newID(),space:newID(),title:name)) }
                        }.disabled(name.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty || name.utf16.count > 100 || desk.busy)
                    }
                case .review:
                    if let item = desk.review { ReviewView(desk:desk,item:item).id(item.id) }
                    else { Text("This decision was made on another device.") }
                case .history:
                    HistoryView(desk:desk)
                }
            }
    }
    var title: String {
        switch panel {
        case .account:
            if desk.entrance != nil {return ""}
            return desk.account==nil ? "Carry":"Account & devices"
        case .shortcuts:return "Keyboard shortcuts"
        case .calendar:return "Calendar"
        case .focus:return "Focus"
        case .lecture:return "Lost Here"
        case .practice:return "Practice"
        case .office:return "Office hours"
        case .tools:return "Switchbook"
        case .paper:return "Paper Twin"
        case .ask:return "Ask Carry"
        case .memory:return "Project memory"
        case .voice:return "Voice answers"
        case .spare:return "Spare Five"
        case .sync:return "Sync"
        case .lastBar:return "Last Bar"
        case .alerts:return "Notifications"
        case .study:return "Reference"
        case .windowDrafts:return "Compare drafts"
        case .inspector:return "Note inspector"
        case .intake:return "Capture"
        case .deviceSettings:return "This device"
        case .localReview:return "Review"
        case .space: return "New space"
        case .portable:return "Import & export"
        case .sessions:return "Work sessions"
        case .clips:return "Quick capture"
        case .places:return "Saved places"
        case .savePlace:return "Save my place"
        case .search:return desk.account==nil ? "Find on this device":"Search workspace"
        case .sharing: return "Sharing"
        case .feedback: return "Feedback & sharing"
        case .sources: return "Files & sources"
        case .projects: return "Projects"
        case .decisions: return "Review & alerts"
        case .archive: return "Archive & Trash"
        case .filing: return "Organize note"
        case .review: return "Review changes"
        case .history: return "History"
        }
    }
}

private struct Devices: View {
    @Bindable var desk: Desk
    let account: Account
    @State private var confirmation = false
    @State private var revokeID: String?
    var body: some View {
        Section {
            Label(account.name,systemImage:"person.crop.circle")
            NavigationLink {
                PersonalPanel(desk:desk,owner:account.owner)
            } label:{Label("Account & data",systemImage:"person.text.rectangle")}
                .accessibilityIdentifier("account.data")
            HelpLink(desk:desk)
            LabeledContent("Account",value:account.identity == "workos" ? "Carry" : account.identity == "invite" ? "Private test" : "Development")
            LabeledContent(account.worker.checks == "simulation" ? "Simulated worker" : "Private worker",value:account.worker.label)
            if let date = account.worker.checkedAt?.asDate {
                LabeledContent("Worker last contacted",value:date.formatted(date:.abbreviated,time:.shortened))
            }
            if let last = desk.book.refreshed {
                LabeledContent("Last update",value:last.formatted(date:.abbreviated,time:.shortened))
            }
        }
        Section {
            Button("Sign out",role:.destructive) { confirmation = true }
                .disabled(!desk.stored)
        } footer: { Text("Local drafts stay on this device, available only after you sign in to this account again.") }
        .confirmationDialog("Sign out of Carry?",isPresented:$confirmation,titleVisibility:.visible) {
            Button("Sign out here",role:.destructive) { Task { await desk.signOut() } }
            Button("Sign out everywhere",role:.destructive) { Task { await desk.signOut(everywhere:true) } }
        }
        if let pending = account.worker.pendingCount {
            Section("Text count") {
                if account.worker.status == "capacity" { Text("Waiting for a free worker. Your note stays available.") }
                Button("Check progress") { Task { await desk.refresh() } }.disabled(desk.busy || !desk.stored)
                Button("Cancel count") {
                    let call = Call(action:"cancelCount",owner:account.owner,operation:newID(),job:pending.operation)
                    Task { await desk.perform(call) }
                }.disabled(desk.busy || !desk.stored)
            }
        } else if let mode = desk.book.countMode, let note = desk.book.current {
            Section("Text count") {
                Text("\(note.title.noteTitle) · Saved revision \(note.revision)")
                Text(mode == "simulation" ? "Simulate a word and character count on the test server." :
                        "Send the saved editor text to your private Fly.io worker for a word and character count. Drawings stay out.")
                    .font(.subheadline).foregroundStyle(.secondary)
                Button(mode == "simulation" ? "Simulate text count" : "Count saved text") {
                    let call = Call(action:"countText",owner:account.owner,operation:newID(),note:note.id,mode:mode,base:note.revision)
                    Task { await desk.perform(call) }
                }.disabled(desk.busy || !desk.stored || desk.offline)
            }
        } else if account.worker.checks != nil && desk.book.local != nil {
            Text("Save the current note before requesting a text count.")
        }
        if let jobs = account.worker.jobs, !jobs.isEmpty {
            Section("Recent jobs") {
                ForEach(jobs) { job in
                    if let note = desk.book.note(job.note) {
                        VStack(alignment:.leading,spacing:4) {
                            Text(note.title.noteTitle)
                            Text("Revision \(job.revision) · \(job.label)").font(.caption).foregroundStyle(.secondary)
                            if job.check == "simulation" { Text("Simulated count").font(.caption) }
                            if let result = job.result { Text(result.label).font(.subheadline.weight(.medium)) }
                        }
                    }
                }
            }
        }
        Section("Signed-in devices") {
            ForEach(account.devices) { device in
                HStack {
                    VStack(alignment:.leading,spacing:4) {
                        Text(device.label + (device.id == account.device ? " · This device" : ""))
                        Text(device.seen.asDate,style:.relative).font(.caption).foregroundStyle(.secondary)
                    }
                    Spacer()
                    if device.id != account.device { Button("Revoke",role:.destructive) { revokeID = device.id } }
                }
            }
        }
        .confirmationDialog("End access on this device?",isPresented:Binding(get:{revokeID != nil},set:{if !$0 {revokeID = nil}}),presenting:revokeID) { id in
            Button("End access",role:.destructive) { Task { await desk.perform(Call(action:"revoke",owner:account.owner,device:id)) } }
        }
    }
}
