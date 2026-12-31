import SwiftUI
import PDFKit
import UniformTypeIdentifiers
import PencilKit

struct StudyLayout:View {
    @Bindable var desk:Desk
    @State private var amount:Double?
    @Environment(\.dynamicTypeSize) private var size
    private var pane:StudyPane {desk.book.studyPane}
    var body:some View {
        GeometryReader {bounds in
            let width=bounds.size.width
            let hasPanel=pane.visible || pane.inspectorOpen
            let twin=hasPanel && width>=650 && !size.isAccessibilitySize
            HStack(spacing:0) {
                if twin && pane.leading {source(width);separator(width)}
                EditorView(desk:desk).frame(maxWidth:.infinity).modifier(DeskDrop(desk:desk))
                if twin && !pane.leading {separator(width);source(width)}
            }.safeAreaInset(edge:.bottom) {
                if hasPanel && !twin {
                    HStack {
                        if pane.inspectorOpen {
                            Button("Note inspector",systemImage:"sidebar.right"){desk.panel = .inspector}
                        } else {
                            Button("Open pinned reference",systemImage:"book.pages"){desk.panel = .study}
                        }
                        Button("Close panel",systemImage:"xmark"){desk.hideSource()}.labelStyle(.iconOnly)
                    }.buttonStyle(.bordered).padding(6)
                }
            }
        }
    }
    private func source(_ width:CGFloat)->some View {
        Group {
            if pane.inspectorOpen {NoteInspector(desk:desk)}
            else {StudyPaneView(desk:desk)}
        }
        .frame(width:max(280,min(width-340,width*(amount ?? pane.fraction))))
    }
    private func separator(_ width:CGFloat)->some View {
        ZStack {
            Color.shelf
            Capsule().fill(.secondary).frame(width:3,height:54)
        }.frame(width:14).contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance:1,coordinateSpace:.global).onChanged{v in
                let delta=(pane.leading ? 1.0 : -1.0)*v.translation.width/width
                amount=max(0.28,min(0.68,pane.fraction+delta))
            }.onEnded{_ in
                var value=pane
                value.fraction=amount ?? value.fraction
                amount=nil
                desk.setStudy(value)
            })
            .accessibilityElement().accessibilityLabel(pane.inspectorOpen ? "Inspector width":"Reference width")
            .accessibilityValue("\(Int(pane.fraction*100)) percent")
            .accessibilityAdjustableAction {direction in
                var next=pane
                next.fraction=min(0.68,max(0.28,pane.fraction+(direction == .increment ? 0.05 : -0.05)))
                desk.setStudy(next)
            }
    }
}

struct StudyPaneView:View {
    @Bindable var desk:Desk
    @State private var loaded:StudyDocument?
    @State private var available:[StudySource]=[]
    @State private var failure=""
    @State private var choose=false
    @State private var reading=false
    @State private var refresh=0
    @State private var locallySaved=false
    @State private var review:StudyRevision?
    @State private var preparing=false
    @Environment(\.scenePhase) private var phase
    private var previous:[StudySource] {
        guard let old=desk.book.study?.visited else {return []}
        return old.values.filter{$0.permitted(in:desk.book) && !project.contains($0)}.sorted{$0.name<$1.name}
    }
    private var pane:StudyPane {desk.book.studyPane}
    private var source:StudySource? {pane.source}
    private var project:[StudySource] {
        (desk.account?.library?.files ?? []).filter{$0.kind=="pdf" && $0.provider=="local" && $0.space==desk.book.studyScope}.map(StudySource.init)
    }
    private var key:String {(desk.session?.fileKey ?? "guest")+"/"+(desk.book.studyScope ?? "")+"/"+(source?.id ?? "")+"/\(refresh)"}
    private var updated:StudySource? {project.first{$0.file==source?.file && $0.digest != source?.digest}}
    var body:some View {
        VStack(spacing:0) {
            HStack {
                Menu {
                    Button("Open PDF from Files",systemImage:"folder"){choose=true}
                    if !project.isEmpty {
                        Section("Project PDFs") {
                            ForEach(project){s in Button(s.name){pin(s)}}
                        }
                    }
                    if !previous.isEmpty {
                        Section("Earlier revisions") {
                            ForEach(previous){s in Button(s.name+" · "+s.revision){pin(s)}}
                        }
                    }
                    if !available.isEmpty {
                        Section("Device copies") {
                            ForEach(available) {s in Button(s.name){pin(s)}}
                        }
                    }
                    if source != nil {
                        if source?.local==nil,let loaded {
                            Button(locallySaved ? "Remove downloaded copy":"Keep PDF offline") {cache(loaded)}
                        }
                        Button("Unpin PDF"){var next=pane;next.source=nil;desk.setStudy(next)}
                    }
                    Button("Swap sides",systemImage:"arrow.left.arrow.right"){
                        var next=pane;next.leading.toggle();desk.setStudy(next)
                    }.keyboardShortcut(WorkspaceKey.swap.binding)
                } label:{
                    HStack {Image(systemName:"book.pages");Text(source?.name ?? "Reference").font(.headline).lineLimit(1)
                        Image(systemName:"chevron.down").font(.caption)}
                }.accessibilityLabel("Choose a reference")
                Spacer()
                Button("Close reference",systemImage:"xmark"){desk.hideSource()}
                    .labelStyle(.iconOnly).frame(minWidth:44,minHeight:44)
            }.padding(.horizontal,10).background(Color.paper)
            if let updated {
                HStack {
                    Text("A newer PDF is available. Your marks are on the earlier copy.")
                    if preparing {ProgressView()}
                    else if let loaded {Button("Review version"){Task {await compare(loaded,with:updated)}}}
                    else {Button("Open latest"){pin(updated)}}
                }.font(.caption).padding(8)
            }
            if !failure.isEmpty {
                HStack {Text(failure).font(.footnote);Button("Retry"){refresh+=1}}.padding()
            }
            if let loaded,loaded.source==source,loaded.source.permitted(in:desk.book) {
                StudyReader(desk:desk,document:loaded).id(loaded.source.id)
            } else if reading {Spacer();ProgressView("Checking PDF");Spacer()}
            else {
                ScrollView {
                    VStack(alignment:.leading,spacing:16) {
                        Text("Read beside your notes").font(.system(.title2,design:.serif,weight:.semibold))
                        Text("Pick a PDF to pin here. The original stays unchanged. Your marks stay on this device.")
                            .font(.callout).foregroundStyle(.secondary)
                        Button("Open PDF from Files",systemImage:"folder"){choose=true}
                            .buttonStyle(.borderedProminent).controlSize(.large)
                        if !project.isEmpty {Text("This project").font(.headline)}
                        ForEach(project){s in Button(s.name,systemImage:"doc.richtext"){pin(s)}}
                        if !available.isEmpty {Text("Device copies").font(.headline)}
                        ForEach(available){s in Button(s.name,systemImage:"doc"){pin(s)}}
                    }.padding(18).frame(maxWidth:.infinity,alignment:.leading)
                }
            }
        }.background(Color.paper).task(id:key){await load()}
            .sheet(item:$review){plan in
                if !desk.locked,desk.session?.expired==false,plan.current(in:desk.book,paragraph:desk.citedParagraph) {
                    ReviewStudyRevision(desk:desk,plan:plan,choices:plan.proposed)
                        .accessibilityHidden(phase != .active)
                        .overlay {if phase != .active {PrivacyCover()}}
                } else {
                    VStack(spacing:16) {
                        Text("The note, PDF or access changed. Open the PDF again.")
                        Button("Close"){review=nil}
                    }.padding()
                }
            }
            .fileImporter(isPresented:$choose,allowedContentTypes:[.pdf]){result in
                guard case .success(let url)=result,let scope=desk.book.studyScope else {return}
                let owner=desk.book.owner
                Task {
                    do {
                        let data=try await Task.detached{try PickedSource.read(url)}.value
                        guard owner==desk.book.owner,scope==desk.book.studyScope,!desk.locked else {return}
                        guard let pdf=PDFDocument(data:data.bytes),!pdf.isLocked,pdf.pageCount>0 else {throw PickedSource.Problem.type}
                        let item=try desk.inboxFiles.keep(data,origin:"picked")
                        pin(StudySource(item,space:scope))
                    }catch {failure="Download an unlocked PDF of up to 8 MB in Files and try again."}
                }
            }
    }
    private func compare(_ earlier:StudyDocument,with next:StudySource) async {
        guard !preparing else {return}
        guard !desk.locked,desk.session?.expired==false,
              let point=StudyReviewPoint(book:desk.book,earlier:earlier.source,updated:next,paragraph:desk.citedParagraph) else {
            failure=desk.book.region.label("The note, PDF or access changed. Open the PDF again.")
            return
        }
        preparing=true
        failure=""
        defer{preparing=false}
        guard let reply=await desk.readFile(next.space,next.file,next.revision,include:"original"),
              let bytes=reply.original,earlier.source==source,updated==next else {
            failure="Reconnect to compare the two PDFs.";return
        }
        let old=desk.book.study?.marks[earlier.source.id] ?? [:]
        let existing=desk.book.study?.marks[next.id] ?? [:]
        let original=earlier.original
        let before=earlier.source
        do {
            let plan=try await Task.detached {
                try StudyRevision(earlier:StudyDocument(data:original,source:before),
                                  updated:StudyDocument(data:bytes,source:next),marks:old,existing:existing,point:point)
            }.value
            guard !desk.locked,desk.session?.expired==false,plan.current(in:desk.book,paragraph:desk.citedParagraph) else {
                failure=desk.book.region.label("The note, PDF or access changed. Open the PDF again.")
                return
            }
            review=plan
        } catch {failure="Comparison unavailable. The original is unchanged."}
    }
    private func pin(_ source:StudySource) {
        var next=pane
        next.visible=true
        next.source=source
        next.move(0)
        desk.setStudy(next)
        refresh+=1
    }
    private func cache(_ loaded:StudyDocument) {
        guard loaded.source==source,loaded.source.permitted(in:desk.book) else {return}
        let url=loaded.source.cache(in:desk.inboxFiles.folder)
        do {
            if locallySaved {try FileManager.default.removeItem(at:url)}
            else {try desk.inboxFiles.prepare();try loaded.original.write(to:url,options:[.atomic,.completeFileProtection])}
            locallySaved.toggle()
        }catch {failure="Couldn’t change the downloaded copy. Check storage and retry."}
    }
    private func load() async {
        loaded=nil;failure="";locallySaved=false;reading=false
        guard let scope=desk.book.studyScope else {available=[];return}
        available=(try? desk.inboxFiles.drafts().filter{$0.ext=="pdf"}.map{StudySource($0,space:scope)}) ?? []
        guard let target=source,target.permitted(in:desk.book) else {return}
        reading=true
        defer {if !Task.isCancelled {reading=false}}
        do {
            let bytes:Data
            if let local=target.local {bytes=try desk.inboxFiles.read(local)}
            else if let item=desk.book.offlinePacks.flatMap(\.entries).first(where:{$0.meta.file==target.file && $0.meta.revision==target.revision && $0.meta.digest==target.digest && $0.accessible(in:desk.book,now:Date(),exact:false)}),
                    let copy=try? desk.packFiles?.read(item) {
                bytes=copy
            } else if let file=try? Data(contentsOf:target.cache(in:desk.inboxFiles.folder)),file.sha256==target.digest {
                locallySaved=true;bytes=file
            } else {
                guard let response=await desk.readFile(scope,target.file,target.revision,include:"original"),
                      let original=response.original else {throw CarryIssue.unconfirmed}
                bytes=original
            }
            guard !Task.isCancelled,source==target,!desk.locked,target.permitted(in:desk.book) else {return}
            let document=try StudyDocument(data:bytes,source:target)
            if pane.page>=document.pdf.pageCount {var next=pane;next.move(0);desk.setStudy(next)}
            loaded=document
        } catch {
            if !Task.isCancelled && source==target {failure="This exact PDF isn’t available. Reconnect or restore the local file."}
        }
    }
}
