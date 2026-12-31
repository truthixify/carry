import SwiftUI
import UniformTypeIdentifiers
import PDFKit

struct PortablePanel:View {
    @Bindable var desk:Desk
    @State private var copy:PortableDesk
    @State private var pick=false
    @State private var folder=false
    @State private var enlarged=false
    @Environment(\.scenePhase) private var phase
    init(desk:Desk,account:Account,space:String?,note:String?,outgoing:Bool=false) {
        self.desk=desk
        _copy=State(initialValue:PortableDesk(account:account,space:space,note:note,outgoing:outgoing))
    }
    var body:some View {
        @Bindable var state=copy
        Form {
            if !desk.message.isEmpty || !desk.stored { Section {Notice(desk:desk)} }
            controls
            contents
        }
        .fileImporter(isPresented:$pick,allowedContentTypes:folder ? [.folder]:[.data],
                      allowsMultipleSelection:!folder) { value in
            switch value {
            case .success(let urls):copy.pick(urls,folder:folder,desk:desk)
            case .failure:copy.warning="Couldn’t open this selection. Choose a downloaded copy in Files."
            }
        }
        .fileExporter(isPresented:$state.saveFile,document:copy.document,
                      contentTypes:[copy.item?.kind=="pdf" ? .pdf:.zip],defaultFilename:copy.item?.name) { outcome in
            copy.document=nil
            switch outcome {
            case .failure:copy.warning="Couldn’t save here. Your original is unchanged. Choose another location or try again."
            case .success:copy.didSave=true
            }
        } onCancellation: {
            copy.document=nil;copy.warning="Save cancelled. You can try again."
        }
        .fullScreenCover(isPresented:$enlarged) {
            NavigationStack {
                if let bytes=copy.pdf {
                    ReadingPDF(bytes:bytes).privacySensitive()
                        .navigationTitle("Submission preview").navigationBarTitleDisplayMode(.inline)
                        .toolbar {Button("Done"){enlarged=false}}
                }
            }
        }
        .onChange(of:desk.account?.cursor) {_,_ in
            guard copy.item?.space != nil || copy.tab == .list else {return}
            copy.choose(.list,desk:desk)
        }
        .onChange(of:phase) {_,next in
            if next == .background {enlarged=false;copy.pdf=nil}
        }
        .onChange(of:desk.panel) {_,_ in copy.reset()}
    }
    private var controls:some View {
        Section {
            Picker("Transfer options",selection:Binding(get:{copy.tab},set:{copy.choose($0,desk:desk)})) {
                ForEach(PortableDesk.Tab.allCases,id:\.self){Text($0.rawValue).tag($0)}
            }.pickerStyle(.segmented).disabled(copy.loading || desk.busy)
            if !copy.warning.isEmpty {Text(copy.warning).foregroundStyle(.secondary)}
            if copy.item != nil && !copy.loading {
                Button("All transfers",systemImage:"chevron.left") {copy.choose(.list,desk:desk)}
            }
        }
    }
    @ViewBuilder private var contents:some View {
        if copy.loading {
            Section {
                ProgressView(value:copy.fraction) {Text(copy.status)}
                if let id=copy.operation {
                    Button("Pause and keep transfer") {copy.choose(.list,desk:desk)}
                    Button("Cancel and remove",role:.destructive){copy.discard(id,desk:desk)}
                }
            }
        } else if let item=copy.item,item.ready,let report=item.report {
            CopyReview(desk:desk,copy:copy,item:item,report:report,enlarged:$enlarged)
        } else if copy.tab == .incoming || copy.item?.incoming==true {
            incoming
        } else if copy.tab == .outgoing {
            if let account=desk.account {ExportOptionsView(desk:desk,copy:copy,account:account)}
        } else {transfers}
    }
    @ViewBuilder private var incoming:some View {
        let ready=copy.item.map{$0.received==$0.bytes} ?? false
        Section {
            if let item=copy.item {
                Text("Resume "+item.title).font(.headline)
                if !ready {Text("Choose the original files or folder. Completed portions will be reused.")}
            } else {Text("Bring Markdown, text, CSV, other files or an editable Carry ZIP into a new project.")}
            if !ready {
                Button("Choose files",systemImage:"doc.badge.plus"){folder=false;pick=true}
                Button("Choose folder",systemImage:"folder"){folder=true;pick=true}
            }
        } header:{Text("Import into Carry")} footer:{
            Text("Up to 200 files, 8 MB each and 32 MB total. Hidden files and symbolic links are skipped.")
        }
        if let files=copy.selected {
            Section {
                DisclosureGroup("\(files.files.count) selected · "+ByteCountFormatter.string(fromByteCount:Int64(files.bytes),countStyle:.file)) {
                    ForEach(files.files,id:\.path) { file in Text(file.path).font(.footnote) }
                }
                if files.skipped>0 {Text("Skipped \(files.skipped) hidden or unsupported items.")}
                if copy.item==nil {
                    TextField("New project name",text:$copy.title)
                    Picker("If the name is taken",selection:$copy.keepName) {
                        Text("Add a number").tag(false)
                        Text("Keep both names").tag(true)
                    }
                }
            }
        }
        if ready || copy.selected != nil {
            Section {
                Button("Review import"){copy.review(desk)}
                    .disabled(copy.title.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty || copy.title.utf16.count>100)
            } footer:{Text("Your account will keep a temporary copy for 24 hours. Confirm the mapping before creating the project.")}
        }
    }
    @ViewBuilder private var transfers:some View {
        Section {
            Button("Refresh transfers",systemImage:"arrow.clockwise"){copy.reload(desk)}
            if copy.transfers.isEmpty {Text("No transfers to finish.").foregroundStyle(.secondary)}
            ForEach(copy.transfers) {item in
                Button {copy.inspect(item)} label:{
                    VStack(alignment:.leading,spacing:4) {
                        Text(item.label).font(.headline)
                        Text(item.typeName+" · "+(item.ready ? "Ready":item.incoming ? "Resume upload":"Preparing"))
                        Text("Until "+item.expiry.formatted(date:.abbreviated,time:.shortened))
                            .font(.footnote).foregroundStyle(.secondary)
                    }
                }.disabled(!item.incoming && !item.ready)
                    .accessibilityLabel("Review "+item.label)
                    .swipeActions {Button("Remove",role:.destructive){copy.discard(item.id,desk:desk)}}
            }
        } header:{Text("Temporary copies")} footer:{
            Text("Copies expire in 24 hours. Workspace changes can expire exports sooner. Swipe left on a transfer to remove it.")
        }
    }
}

private struct ExportOptionsView:View {
    @Bindable var desk:Desk
    @Bindable var copy:PortableDesk
    let account:Account
    var body:some View {
        let project=account.spaces.first{$0.id==copy.options.space}
        let notes=account.notes.filter{$0.space==copy.options.space}
        let note=notes.first{$0.id==copy.options.note}
        let restricted=note.map{project?.details.items[$0.id]?.private==true} ?? false
        let editable=copy.options.format=="editable"
        let invalid = !copy.revision.isEmpty && !(1...max(note?.revision ?? 0,1)).contains(Int(copy.revision) ?? 0)
        if account.spaces.isEmpty {Text("Create or import a project first.")}
        else {
            Section("Saved work") {
                Picker("Format",selection:$copy.options.format) {
                    Text("Submission PDF").tag("pdf")
                    Text("Editable ZIP").tag("editable")
                }.onChange(of:copy.options.format){_,_ in
                    copy.options.history=false;copy.options.audio=false;copy.options.transcripts=false
                }
                Picker("Project",selection:$copy.options.space) {
                    ForEach(account.spaces) {s in Text(s.display(in:account.spaces)).tag(s.id)}
                }.onChange(of:copy.options.space){_,_ in copy.options.note=nil;copy.revision="";copy.options.privateNotes=false}
                Picker("Contents",selection:$copy.options.note) {
                    Text("Whole project").tag(String?.none)
                    ForEach(notes){n in Text(n.title.noteTitle).tag(Optional(n.id))}
                }.onChange(of:copy.options.note){_,_ in copy.revision="";copy.options.privateNotes=false}
                if let note,!copy.options.history {
                    TextField("Saved revision · Latest \(note.revision)",text:$copy.revision).keyboardType(.numberPad)
                    if invalid {Text("Choose a revision from 1 to \(note.revision), or clear the field for the latest.")}
                }
            }
            Section {
                Toggle("Include comments and questions",isOn:$copy.options.annotations)
                if note==nil || restricted {Toggle("Include private notes",isOn:$copy.options.privateNotes)}
                if editable {
                    Toggle("Include earlier revisions",isOn:$copy.options.history)
                        .onChange(of:copy.options.history){_,_ in copy.revision=""}
                    Toggle("Include recordings",isOn:$copy.options.audio).onChange(of:copy.options.audio){_,value in
                        if !value {copy.options.transcripts=false}
                    }
                    if copy.options.audio {Toggle("Include linked transcripts",isOn:$copy.options.transcripts)}
                }
            } footer:{
                Text(editable ? "Restore the unchanged ZIP in a new project. Open Markdown and CSV separately. Originals can contain personal information.":
                     "Only saved content is included. Local drafts, private comments, guest details and recordings stay out unless a supported option is selected.")
            }
            if restricted && !copy.options.privateNotes {Text("This note is private. Include private notes before exporting.")}
            Button(editable ? "Review editable copy":"Preview PDF"){copy.prepare(desk)}
                .disabled(project==nil || (copy.options.note != nil && note==nil) || invalid || (restricted && !copy.options.privateNotes))
        }
    }
}

private struct CopyReview:View {
    @Bindable var desk:Desk
    @Bindable var copy:PortableDesk
    let item:ProjectTransfer
    let report:CopyReport
    @Binding var enlarged:Bool
    var body:some View {
        Section(item.typeName) {
            Text(item.label).font(.headline)
            Text(report.totals)
            if let count=report.printPages {Text("\(count) "+(count==1 ? "page":"pages")+" · "+item.size)}
            if item.incoming {Text("Creates a separate project. No grants, invitations, alarms or pending actions will be restored.")}
            Text("Until "+item.expiry.formatted(date:.abbreviated,time:.shortened)).font(.footnote).foregroundStyle(.secondary)
        }
        if !report.omissions.isEmpty {
            Section("Left out") {
                ForEach(report.omissions,id:\.reason) {o in LabeledContent(o.reason,value:String(o.count))}
            }
        }
        if !report.warnings.isEmpty {
            Section("Check before continuing") {
                ForEach(Array(report.warnings.enumerated()),id:\.offset){_,text in Text(text)}
            }
        }
        Section {
            DisclosureGroup((item.incoming ? "Preview mapping":"Included items")+" (\(report.entries.count))") {
                ForEach(Array(report.entries.enumerated()),id:\.offset){_,entry in
                    VStack(alignment:.leading) {Text(entry.path);Text(entry.result).font(.footnote).foregroundStyle(.secondary)}
                }
            }
        }
        if item.kind=="pdf" {
            Section("PDF preview") {
                if let bytes=copy.pdf {
                    ReadingPDF(bytes:bytes).frame(height:356).privacySensitive().accessibilityLabel("Submission page")
                    Button("Read full screen",systemImage:"arrow.up.left.and.arrow.down.right"){enlarged=true}
                } else {
                    Button("Show PDF preview"){copy.download(desk,showPreview:true)}
                }
            }
        }
        Section {
            if item.incoming {
                Button("Import as new project"){Task {await copy.confirm(desk)}}.disabled(desk.busy || !desk.stored)
            } else {
                if copy.didSave {Label("Copy saved to Files",systemImage:"checkmark.circle")}
                Button(item.kind=="pdf" ? "Save PDF to Files":"Save ZIP to Files",systemImage:"square.and.arrow.down") {
                    copy.download(desk,showPreview:false)
                }
            }
            Button(item.incoming ? "Cancel import":"Remove temporary copy",role:.destructive) {
                copy.discard(item.id,desk:desk)
            }.disabled(desk.busy)
        }
        if let space=item.space,item.anchor != nil,let proof=item.proof {
            ForEach(desk.account?.library?.box ?? []) {link in
                if let connection=link.id,let folder=link.folder,link.space==space,
                    ["active","renamed","moved"].contains(link.status ?? "") {
                    Section {
                        Text(link.label+" · Folder "+folder)
                        Text(link.sample ? "This simulation stays in Carry.":"People with access to this folder may read the new copy.")
                        Button(link.sample ? "Review sample file copy":"Review separate Box file") {
                            let fields:SectionBlock=["kind":.string("previewFile"),"transfer":.string(item.id),
                                "proof":.string(proof),"connection":.string(connection)]
                            let call=BoxCall(action:"box",owner:copy.owner,space:space,operation:newID(),command:fields)
                            Task {
                                if let id=await desk.projectCall(call)?.receipt?.decision {desk.inbox(id)}
                            }
                        }.disabled(desk.busy)
                    } footer:{Text("Sending a copy requires separate approval.")}
                }
            }
        }
    }
}

struct ReadingPDF:UIViewRepresentable {
    let bytes:Data
    var startPage:Int=0
    func makeUIView(context:Context)->PDFView {
        let view=PDFView()
        view.displayMode = .singlePageContinuous
        view.document=PDFDocument(data:bytes)
        view.autoScales=true
        if startPage>0,let document=view.document,startPage<document.pageCount,let page=document.page(at:startPage) {
            view.go(to:page)
        }
        return view
    }
    func updateUIView(_ view:PDFView,context:Context) {}
}
