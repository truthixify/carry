import SwiftUI
import PDFKit
import UniformTypeIdentifiers

// Files receives the exact document that was previewed. Re-check the current
// account, source and local layers whenever the review might have gone stale.
struct StudyExport:Identifiable {
    let id=newID()
    let source:StudySource
    let original:Data
    let page:Int
    let marked:Bool
    private let note:String?
    private let owner:String
    private let device:String?
    private let head:StudySource?
    private let marks:[Int:StudyMark]

    var filename:String {
        let leaf=(source.name as NSString).lastPathComponent
        return (marked ? "Marked ":"")+(leaf.isEmpty ? "Document.pdf":leaf)
    }

    init?(_ document:StudyDocument,marked:Bool,in book:Notebook) {
        source=document.source
        original=document.original
        page=book.studyPane.page
        self.marked=marked
        note=book.selected
        owner=book.owner
        device=book.account?.device
        head=source.local==nil ? book.pdfFile(source).map(StudySource.init):nil
        marks=marked ? book.study?.marks[document.source.id] ?? [:]:[:]
        guard current(in:book) else {return nil}
    }

    func current(in book:Notebook,at now:Date=Date())->Bool {
        guard book.owner==owner,book.account?.device==device,book.selected==note,
              book.studyPane.source==source,source.permitted(in:book),
              !marked || (book.study?.marks[source.id] ?? [:])==marks else {return false}
        if let account=book.account {
            guard (account.offlineUntil ?? 0)>now.alertMS,
                  account.library?.closed.contains(where:{$0.note==nil ? $0.space==source.space:$0.note==note}) != true
            else {return false}
        }
        if source.local != nil {return true}
        guard let head,head==book.pdfFile(source).map(StudySource.init) else {return false}
        return head.revision != source.revision || head.digest==source.digest
    }

    func checkLocalFile(_ inbox:DeviceInbox)throws {
        if let item=source.local {
            guard inbox.owner==(device==nil ? nil:owner),try inbox.read(item)==original else {throw CarryIssue.unconfirmed}
        }
    }

    func prepare(in inbox:DeviceInbox)throws ->Data {
        try checkLocalFile(inbox)
        try Task.checkCancellation()
        let document=try StudyDocument(data:original,source:source)
        guard marked else {return document.original}
        let data=try document.flattened(marks)
        guard let result=PDFDocument(data:data),result.pageCount==document.pdf.pageCount else {throw CarryIssue.unconfirmed}
        return data
    }
}

struct ReviewStudyExport:View {
    let desk:Desk
    let copy:StudyExport
    let onSaved:()->Void
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var phase
    @State private var data:Data?
    @State private var failure=false
    @State private var preparing=true
    @State private var saving=false
    @State private var checking=false
    @State private var expired=false
    @State private var attempt=0

    private var deadline:Int64? {
        [desk.session?.expiresAt,desk.book.account?.offlineUntil].compactMap{$0}.min()
    }
    private var allowed:Bool {
        !expired && !desk.locked && desk.session?.expired != true && desk.session?.owner==desk.book.account?.owner
            && copy.current(in:desk.book)
    }

    var body:some View {
        NavigationStack {
            Group {
                if !allowed {
                    ContentUnavailableView("Preview unavailable",systemImage:"doc.badge.clock",
                        description:Text("The note, PDF or access changed. Open the PDF again."))
                } else if let data {
                    VStack(spacing:0) {
                        ReadingPDF(bytes:data,startPage:copy.page)
                        VStack(spacing:8) {
                            Text(verbatim:copy.filename).font(.callout.bold()).lineLimit(2)
                                .accessibilityIdentifier("study.export.name")
                            if copy.marked {
                                Text("This copy includes ink, highlights and margin notes from every page.").font(.footnote)
                            } else {
                                Text("The original PDF excludes all Carry marks and margin notes.").font(.footnote)
                            }
                            if failure {Text("Choose another location to save your copy.").font(.callout).foregroundStyle(.red)}
                            Button("Save to Files",systemImage:"folder") {save()}
                                .buttonStyle(.borderedProminent).controlSize(.large)
                                .disabled(saving || checking || phase != .active)
                        }.multilineTextAlignment(.center).padding()
                    }
                } else if preparing {ProgressView("Preparing PDF")}
                else {
                    ContentUnavailableView {
                        Label("Preview unavailable",systemImage:"doc.badge.ellipsis")
                    } description:{
                        Text("The PDF could not be prepared. Your marks and original are unchanged.")
                    } actions:{
                        Button("Retry"){attempt+=1}
                    }
                }
            }
            .navigationTitle(copy.marked ? "Marked PDF":"Original PDF")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement:.cancellationAction) {Button("Cancel"){dismiss()}} }
            .accessibilityHidden(phase != .active)
            .overlay {if phase != .active {PrivacyCover()}}
        }
        .task(id:attempt){await prepare()}
        .task(id:deadline){
            guard let deadline else {return}
            try? await Task.sleep(for:.seconds(max(0,deadline.asDate.timeIntervalSinceNow)))
            if !Task.isCancelled,deadline==self.deadline {expired=true}
        }
        .onChange(of:allowed) {if !allowed {saving=false;data=nil}}
        .fileExporter(isPresented:$saving,document:allowed ? data.map{SavedOriginal(data:$0)}:nil,
                      contentType:.pdf,defaultFilename:copy.filename) {result in
            guard allowed else {return}
            switch result {
            case .success: onSaved();dismiss()
            case .failure(let error): failure=(error as? CocoaError)?.code != .userCancelled
            }
        }
    }

    private func prepare() async {
        guard allowed else {return}
        preparing=true
        let inbox=desk.inboxFiles
        let rendering=Task.detached(priority:.userInitiated) {[copy] in try copy.prepare(in:inbox)}
        let result=await withTaskCancellationHandler {await rendering.result} onCancel:{rendering.cancel()}
        guard !Task.isCancelled,allowed else {return}
        data=try? result.get()
        preparing=false
    }
    private func save() {
        guard allowed,!checking,!saving,data != nil else {return}
        checking=true
        let inbox=desk.inboxFiles
        Task {
            defer {checking=false}
            let result=await Task.detached(priority:.userInitiated) {[copy] in try copy.checkLocalFile(inbox)}.result
            guard allowed,phase == .active else {return}
            guard case .success=result else {data=nil;return}
            failure=false
            saving=true
        }
    }
}
