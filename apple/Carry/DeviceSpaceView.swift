import SwiftUI

struct DeviceSpaceView:View {
    @Bindable var desk:Desk
    @Environment(\.scenePhase) private var phase
    @State private var measured:DeviceSpace?
    @State private var failed=false
    @State private var revision=0
    @State private var confirming:RemovableExtras?
    @State private var removing=false
    @State private var removed:Bool?

    private func bytes(_ count:Int)->String {
        ByteCountFormatter.string(fromByteCount:Int64(count),countStyle:.file)
    }
    private var scope:String {
        [desk.book.owner,desk.book.focusDevice,desk.locked ? "locked":"open",String(revision)].joined(separator:"/")
    }
    private var busy:Bool {
        removing || !desk.stored || desk.busy || desk.transferring != nil ||
        !desk.reportingPacks.isEmpty || !desk.checkingPacks.isEmpty
    }
    private func measure() async {
        measured=nil;failed=false;confirming=nil
        let snapshot=desk.book,files=desk.files,login=desk.session,key=scope
        guard !desk.locked else {failed=true;return}
        let result=await Task.detached(priority:.utility) {
            try? DeviceSpace(snapshot,store:files,session:login)
        }.value
        guard !Task.isCancelled,scope==key,login==desk.session else {return}
        measured=result;failed=result==nil
    }

    var body:some View {
        List {
            if let report=measured,!desk.locked,report.owner==desk.book.owner,
               report.device==desk.book.focusDevice,desk.session?.expired != true {
                if let removed {
                    Label(removed ? "Downloads removed":"Review storage again",
                          systemImage:removed ? "checkmark.circle":"exclamationmark.triangle")
                    if !removed {Text("Storage changed or a file could not be removed. Check the updated list.")}
                }
                Section {
                    if let available=report.available {
                        LabeledContent("Available",value:ByteCountFormatter.string(fromByteCount:available,countStyle:.file))
                    }
                    LabeledContent("Notebook and edits",value:bytes(report.notebook))
                        .accessibilityIdentifier("storage.notebook")
                    LabeledContent("Local imports",value:bytes(report.imports))
                    LabeledContent("Recordings",value:bytes(report.recordings))
                    if desk.session != nil && desk.files.window==nil {
                        LabeledContent("Offline readings",value:bytes(report.readings))
                        LabeledContent("Unfinished downloads",value:bytes(report.partials))
                        if report.shared>0 {LabeledContent("Used in multiple packs",value:bytes(report.shared))}
                    }
                    if report.incomplete {
                        Label("Some files could not be measured.",systemImage:"exclamationmark.triangle")
                    }
                } header:{Text("File sizes")} footer:{
                    Text("Sizes are for this notebook and its local files. Available space can change as the system manages storage.")
                }
                Section {
                    Label("Drafts, imports and recordings are kept.",systemImage:"lock")
                        .accessibilityIdentifier("storage.protected")
                    LabeledContent("Drafts",value:String(desk.book.drafts.count))
                    LabeledContent("Waiting for receipts",value:String(desk.book.drafts.filter{$0.pending != nil}.count+desk.book.clips.count))
                    Button("Review pending changes") {desk.panel=desk.account==nil ? .localReview:.sync}
                        .disabled(busy)
                } header:{Text("On this device")}
                if desk.session != nil && desk.files.window==nil && !report.incomplete {
                    Section {
                        if report.extras.isEmpty {Text("No optional readings to remove.")}
                        ForEach(report.extras) {group in
                            if let pack=desk.book.pack(group.id),pack.sequence==group.sequence,pack.current(desk.book) {
                                VStack(alignment:.leading,spacing:8) {
                                    Text(pack.options.goal).font(.headline)
                                    ForEach(group.items) {entry in
                                        Text(entry.meta.name).font(.subheadline)
                                    }
                                    LabeledContent("Removable",value:bytes(group.bytes))
                                    Button("Review removal",role:.destructive){confirming=group}
                                        .buttonStyle(.bordered)
                                        .disabled(busy)
                                }
                            }
                        }
                    } header:{Text("Optional readings")} footer:{
                        Text("Only these downloads will be removed from this device. Originals stay in the project. You may need a connection to download them again.")
                    }
                }
                LabeledContent("Last checked",value:report.measured.formatted(date:.omitted,time:.standard))
            } else if failed || desk.locked || desk.session?.expired==true {
                Label("Storage review unavailable",systemImage:"lock")
            } else {
                ProgressView("Checking storage…")
            }
            Button("Check again"){revision+=1}.disabled(busy)
        }
        .navigationTitle("Device storage")
        .navigationBarTitleDisplayMode(.inline)
        .task(id:scope){await measure()}
        .onChange(of:phase){_,next in
            if next == .active {revision+=1} else {confirming=nil}
        }
        .confirmationDialog("Remove these downloads?",
            isPresented:Binding(get:{confirming != nil},set:{if !$0 {confirming=nil}}),
            titleVisibility:.visible,presenting:confirming) {choice in
            Button("Remove downloads",role:.destructive) {
                guard !busy else {return}
                removing=true
                Task {
                    let success=await desk.removeReviewedExtras(choice)
                    removed=success
                    removing=false;revision+=1
                }
            }
            Button("Cancel",role:.cancel){}
        } message:{choice in
            Text(choice.items.map(\.meta.name).joined(separator:"\n")+"\n"+bytes(choice.bytes))
        }
    }
}
