import SwiftUI
import UniformTypeIdentifiers

struct PersonalPanel:View {
    @Bindable var desk:Desk
    let owner:String
    @State private var info:AccountDetails?
    @State private var issue=""
    @State private var loading=false
    var body:some View {
        Form {
            if desk.locked || desk.account?.owner != owner {Text("Open the original account to continue.")}
            else {
                if !issue.isEmpty {Text(issue)}
                if loading {ProgressView("Checking your account…")}
                if let info,info.owner==owner {
                    Section {
                        LabeledContent("Name",value:info.profile.displayName)
                        LabeledContent("Time zone",value:(info.version>0 ? info.profile:desk.book.region).zoneLabel)
                        LabeledContent("Week starts",value:(info.version>0 ? info.profile:desk.book.region).weekLabel)
                        NavigationLink {RegionPanel(desk:desk,details:info)} label:{
                            Label("Language & region",systemImage:"globe")
                        }.accessibilityIdentifier("region.open")
                    }
                    LocalWorkSection(desk:desk,owner:owner,device:info.device)
                    Section("Saved in Carry") {
                        LabeledContent("Projects",value:String(info.usage.projects))
                        LabeledContent("Notes",value:String(info.usage.notes))
                        LabeledContent("Saved revisions",value:String(info.usage.versions))
                        LabeledContent("Original files",value:String(info.usage.files))
                        LabeledContent("File storage",value:ByteCountFormatter.string(fromByteCount:Int64(info.usage.fileBytes),countStyle:.file))
                        if info.usage.pending>0 {LabeledContent("Waiting or running",value:String(info.usage.pending))}
                        if let usage=info.limits {
                            NavigationLink {AccountUsagePanel(desk:desk,info:info)} label:{
                                Label("Usage & limits",systemImage:usage.warnings.isEmpty ? "chart.bar":"exclamationmark.triangle")
                            }.accessibilityIdentifier("usage.open")
                        }
                    }
                    Section {
                        if info.available != nil {
                            NavigationLink {
                                PersonalExport(desk:desk,info:info)
                            } label:{Label("Download my data",systemImage:"square.and.arrow.down")}
                        } else {Text("Personal copies are unavailable on this service version.")}
                        NavigationLink("What stays where"){RetentionGuide()}
                    } footer:{
                        Text("Includes saved work in your own projects. Review pending changes in Sync before making a copy.")
                    }
                }
                Button("Check account",systemImage:"arrow.clockwise"){Task{await load()}}.disabled(loading)
                if let info,info.owner==owner {
                    Section {
                        NavigationLink {RemovalPanel(desk:desk,info:info)} label:{
                            Label("Delete account",systemImage:"trash").foregroundStyle(.red)
                        }.accessibilityIdentifier("removal.open")
                    }
                }
            }
        }
        .navigationTitle(desk.book.region.label("Account & data")).navigationBarTitleDisplayMode(.inline)
        .task {await load()}
    }
    private func load()async {
        guard !loading,!desk.locked,desk.account?.owner==owner else {return}
        loading=true;issue=""
        defer {loading=false}
        do {info=try await desk.accountDetails()}
        catch {if !Task.isCancelled {info=nil;issue=error.localizedDescription}}
    }
}

struct RetentionGuide:View {
    var body:some View {
        List {
            Section("This device"){
                Text("Notes written before sign-in stay here. Workspace drafts and prepared offline work stay in separate account storage. Signing out locks that storage.")
                Text("A lost device can take unsent work with it. Another device can recover only what Carry accepted.")
                Text("A revoked device loses service access. A disconnected device can retain an earlier copy until it reconnects. Review downloads on each device.")
            }
            Section("Your workspace"){
                Text("Archiving a project pauses its use. Trash keeps the material until you restore it or complete permanent removal. Earlier saved revisions can contain edits you later removed.")
                Text("A personal ZIP can be downloaded for up to 10 minutes. Changes to the workspace can expire it sooner. Project transfers expire after 24 hours. Expired copies are cleared during service activity.")
                Text("Voice answers have their own expiry. Deleting a recording does not delete words you saved into notes. Forgetting a memory removes its association with the source.")
            }
            Section("Other copies"){
                Text("Disconnecting stops future access. Originals and approved copies held by providers, recipients or Files remain under their control.")
                Text("A backup or provider can require separate cleanup. Check the status of an account removal before relying on erasure.")
            }
        }.navigationTitle("What stays where").navigationBarTitleDisplayMode(.inline)
    }
}

struct PersonalExport:View {
    @Bindable var desk:Desk
    @State var info:AccountDetails
    @State private var selection=PersonalSelection()
    @State private var archive:PersonalArchive?
    @State private var busy:Task<Void,Never>?
    @State private var progress:Double=0
    @State private var export=false
    @State private var message=""
    private var live:Bool {
        !desk.locked && desk.session?.expired==false && desk.account?.owner==info.owner && desk.account?.device==info.device
    }
    var body:some View {
        Form {
            if live {
                if !message.isEmpty {Text(message)}
                if let archive {review(archive.receipt)}
                else if busy != nil {
                    Section {
                        if progress==0 {ProgressView("Preparing your copy…")}
                        else {ProgressView("Downloading and checking files",value:progress)}
                        Button("Cancel",role:.cancel){stop()}
                    }
                } else {selectionForm}
            } else {Text("Personal data is locked.")}
        }
        .navigationTitle("Download my data").navigationBarTitleDisplayMode(.inline)
        .onDisappear{if !export {stop()}}
        .onChange(of:live){_,ok in if !ok {stop()}}
        .onChange(of:desk.session){_,_ in stop()}
        .fileExporter(isPresented:$export,document:archive.map{PortableDocument($0.bytes)},
                      contentTypes:[.zip],defaultFilename:"Carry personal copy.zip"){result in
            switch result {
            case .success:archive=nil;message="Saved to Files. Keep this copy private."
            case .failure:message="Couldn’t save the file. Check free space or choose a different folder."
            }
        } onCancellation:{message="Copy ready. Save it to Files or discard it."}
    }
    @ViewBuilder private var selectionForm:some View {
        Section {
            Text("Includes your profile, device labels and memory settings. Add saved work from projects you own. Private notes are included in each project you select.")
            if !desk.book.activeChanges.isEmpty {Label("Changes still waiting in Sync are excluded.",systemImage:"exclamationmark.circle")}
        }
        LocalWorkSection(desk:desk,owner:info.owner,device:info.device,selection:selection)
        if !info.current.isEmpty {
            Section {
                let all=selection.projects.count==info.current.count
                Button(all ? "Clear projects":"Select all projects"){
                    selection.projects=all ? []:Set(info.current.map(\.id))
                }
                ForEach(info.current){space in
                    Toggle(projectLabel(space),isOn:Binding(get:{selection.projects.contains(space.id)},set:{on in
                        if on {selection.projects.insert(space.id)} else {selection.projects.remove(space.id)}
                    }))
                }
            } header:{Text("Projects · \(selection.projects.count) of \(info.current.count)")}
            footer:{Text("Restore a project from Archive & Trash to include it. Shared projects owned by others stay out.")}
        }
        Section {
            Toggle("Earlier note revisions",isOn:$selection.history)
            Toggle("Recordings and voice transcripts",isOn:$selection.audio)
            Toggle("Unfiled captures",isOn:$selection.inbox)
        } footer:{
            Text("Earlier revisions may contain removed words and drawings. Selected projects include tool history, study answers, files and calendar entries. Guest conversations stay out.")
        }
        Section {
            Button(info.requiresSignIn ? "Verify and prepare ZIP":"Prepare ZIP",systemImage:"doc.zipper"){prepare()}
                .accessibilityIdentifier("account.prepareCopy")
                .disabled(desk.busy || !desk.stored)
            Button("Refresh selection"){reload()}
        } footer:{
            Text("Carry checks your sign-in before making a copy. Up to 32 MB per ZIP. Choose fewer projects if needed. Check the summary before saving to Files.")
        }
    }
    private func projectLabel(_ project:AccountDetails.Available)->String {
        guard info.current.filter({$0.title==project.title}).count>1 else {return project.title}
        return project.title+" · "+project.id.prefix(6)
    }
    @ViewBuilder private func review(_ copy:PersonalCopy)->some View {
        Section {
            Label("ZIP verified · "+copy.size,systemImage:"checkmark.circle")
            LabeledContent("Created",value:copy.created.asDate.formatted(date:.abbreviated,time:.shortened))
            if copy.inventory==nil {ForEach(info.selection(selection.projects)){p in Text(projectLabel(p))}}
            LabeledContent("Notes",value:String(copy.notes))
            LabeledContent("Revisions",value:String(copy.versions))
            LabeledContent("Handwritten pages",value:String(copy.pages))
            LabeledContent("Originals",value:String(copy.originals))
            LabeledContent("Recordings",value:String(copy.recordings))
            LabeledContent("Tools",value:String(copy.tools))
        }
        if let inventory=copy.inventory {
            let projects=info.selection(selection.projects)
            Section {
                ForEach(inventory.projects.indices,id:\.self){i in
                    let item=inventory.projects[i]
                    if projects.indices.contains(i),projects[i].id==item.id {
                        DisclosureGroup(projectLabel(projects[i])) {
                            PersonalProjectContents(counts:item.counts,index:i)
                        }
                    }
                }
                if inventory.includes.inbox {
                    DisclosureGroup("Unfiled captures"){
                        LabeledContent("Items",value:inventory.unfiled.items.formatted())
                        LabeledContent("Originals",value:inventory.unfiled.originals.formatted())
                        LabeledContent("Recordings",value:inventory.unfiled.recordings.formatted())
                    }
                }
                if projects.isEmpty && !inventory.includes.inbox {
                    Text("This ZIP includes only account details and settings.")
                }
            } header:{Text("Inside this ZIP")} footer:{
                Text("Open inventory.json in the ZIP to compare file names, sizes and checksums. Device-only drafts stay on their original device.")
            }
        }
        if !copy.omissions.isEmpty {
            Section("Left out"){
                ForEach(copy.omissions.indices,id:\.self){i in
                    let item=copy.omissions[i]
                    LabeledContent(item.reason,value:String(item.count))
                }
            }
        }
        Section {
            Button("Save ZIP to Files",systemImage:"square.and.arrow.down"){if live {export=true}}
            Button("Discard copy",role:.destructive){stop()}
        } footer:{Text("This ZIP is unencrypted. Anyone with the file can read it. Carry cannot remove copies you save elsewhere.")}
    }
    private func prepare(){
        guard live,busy==nil else {return}
        message="";progress=0
        busy=Task {
            defer {if !Task.isCancelled {busy=nil}}
            do {
                let result=try await desk.makePersonalCopy(selection,reviewed:info){progress=$0}
                guard live,!Task.isCancelled else {return}
                archive=result
            } catch {
                if !Task.isCancelled {message=error.localizedDescription}
            }
        }
    }
    private func reload(){
        guard live,busy==nil else {return}
        busy=Task{
            defer {if !Task.isCancelled {busy=nil}}
            do {
                let details=try await desk.accountDetails()
                guard live,!Task.isCancelled else {return}
                info=details
                selection.projects.formIntersection(details.current.map(\.id))
                message="Check your selection before preparing the copy."
            } catch {if !Task.isCancelled {message=error.localizedDescription}}
        }
    }
    private func stop(){
        busy?.cancel();busy=nil;progress=0;export=false;archive=nil;message=""
    }
}

private struct PersonalProjectContents:View {
    let counts:PersonalInventory.Counts
    let index:Int
    var body:some View {
        Text("Projects/"+String(format:"%03d",index+1)+"/project.json")
            .font(.footnote.monospaced()).textSelection(.enabled)
        LabeledContent("Notes",value:counts.notes.formatted())
        LabeledContent("Revisions",value:counts.versions.formatted())
        if let latest=counts.latestNote {
            LabeledContent("Latest note revision",value:latest.asDate.formatted(date:.abbreviated,time:.shortened))
        }
        line("Handwritten pages",counts.pages)
        line("Annotations",counts.annotations)
        line("Citations",counts.citations)
        line("Originals",counts.originals)
        line("Recordings",counts.recordings)
        line("Voice answers",counts.voice)
        line("Tools",counts.tools)
        line("Calendar entries",counts.calendar)
        line("Focus sessions",counts.focus)
        line("Practice cards",counts.practice)
        line("Lost Here questions",counts.lecture)
        line("Decisions",counts.decisions)
        line("Planner pages",counts.sheets)
        line("Scanned pages",counts.scans)
    }
    @ViewBuilder private func line(_ label:LocalizedStringKey,_ amount:Int)->some View {
        if amount>0 {LabeledContent(label,value:amount.formatted())}
    }
}
