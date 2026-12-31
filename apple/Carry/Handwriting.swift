import PencilKit
import SwiftUI
import UniformTypeIdentifiers

private struct PaperFocus: FocusedValueKey {
    typealias Value = InkTools
}

extension FocusedValues {
    var paperTools:InkTools? {
        get { self[PaperFocus.self] }
        set { self[PaperFocus.self] = newValue }
    }
}

// The paper options menu is transient. Route shortcuts to the visible scene.
struct PaperCommands: Commands {
    @FocusedValue(\.paperTools) private var tools

    var body: some Commands {
        CommandMenu("Paper") {
            if let tools {
                Button("Zoom In") { tools.surface?.zoom(by:1.25) }
                    .keyboardShortcut(WorkspaceKey.zoomIn.binding)
                Button("Zoom Out") { tools.surface?.zoom(by:0.8) }
                    .keyboardShortcut(WorkspaceKey.zoomOut.binding)
                Button("Fit Page") { tools.surface?.fit(full:true) }.keyboardShortcut(WorkspaceKey.fit.binding)
            }
        }
    }
}

// Writing owns the whole scene. Only navigation and the tools in use
// surround the paper. The library and the keyboard editor stay on the desk.
struct Handwriting: View {
    @Bindable var desk: Desk
    let note: String
    @Bindable var tools: InkTools
    @State private var initial:InkPage
    @State private var previousView:PaperPosition?

    init(desk:Desk,note:String,tools:InkTools) {
        self.desk=desk
        self.note=note
        self.tools=tools
        _initial=State(initialValue:desk.book.newSheet)
    }

    @State private var navigator = false
    @State private var bookmarks = false
    @State private var sharing = false
    @State private var importingSheets = false
    @State private var linkedTask:ProjectTask?
    @State private var readingInk = false
    @State private var arranging = false
    @State private var colors = false
    @State private var previewText = false
    @State private var hiddenTools = false
    @State private var caption = ""
    @State private var naming = false
    @State private var addingText=false
    @State private var oversizedText=false
    @State private var paperText=""
    @State private var movingText=false
    @Environment(\.scenePhase) private var phase
    private var pages: [InkPage] { desk.book.visiblePages }
    private var page: InkPage { desk.book.activePage ?? initial }
    private var index: Int { pages.firstIndex(where:{$0.id == page.id}) ?? 0 }
    private var count: Int { max(1,pages.count) }

    private var writingSurface:some View {
        GeometryReader { space in
            let wide = space.size.width >= 780
            VStack(spacing:0) {
                HStack(spacing:wide ? 7 : 1) {
                    Button {
                        desk.setWriting(false)
                    } label: {
                        HStack(spacing:5) {
                            Image(systemName:"chevron.left").fontWeight(.semibold)
                            if wide { Text("Back") }
                        }.frame(minWidth:42,minHeight:44)
                    }
                    .accessibilityLabel("Back to note").keyboardShortcut(.cancelAction)
                    if space.size.width > 960 || (hiddenTools && wide) {
                        Divider().frame(height:20).padding(.horizontal,4)
                        Button { nameNote() } label: {
                            Text(desk.book.title.noteTitle).lineLimit(1)
                                .font(.system(.body,design:.serif,weight:.semibold))
                                .foregroundStyle(.primary)
                                .frame(maxWidth:170,alignment:.leading)
                        }.accessibilityLabel("Rename note")
                    }
                    Spacer(minLength:0)
                    if !hiddenTools {
                        undoRedo
                        if wide { palette }
                    } else {
                        Button("Show tools",systemImage:"pencil.tip.crop.circle") { hiddenTools = false }
                            .font(.subheadline.weight(.medium))
                    }
                    Spacer(minLength:0)
                    if desk.session != nil && desk.book.local != nil && !desk.book.savePaused {
                        Button {
                            Task { await desk.save() }
                        } label: {
                            if desk.isSaving { ProgressView().controlSize(.small).frame(width:40,height:44) }
                            else { Image(systemName:"icloud.and.arrow.up").frame(width:40,height:44) }
                        }.accessibilityLabel(Text(LocalizedStringKey(desk.saveAction)))
                            .disabled(desk.busy || !desk.stored || (desk.isEmpty && desk.book.local?.pending == nil && desk.book.current == nil)).keyboardShortcut(WorkspaceKey.save.binding)
                    }
                    Button { navigator = true } label: {
                        HStack(spacing:5) {
                            Image(systemName:"square.grid.2x2")
                            if wide || pages.count > 1 {
                                Text("\(index+1)/\(count)").font(.subheadline.monospacedDigit())
                            }
                        }.frame(minWidth:40,minHeight:44)
                    }.accessibilityLabel("Notebook pages").accessibilityValue("Page \(index+1) of \(count)")
                    .accessibilityAdjustableAction {direction in
                        switch direction {
                        case .increment:if index+1<pages.count {desk.showPage(pages[index+1])}
                        case .decrement:if index>0 {desk.showPage(pages[index-1])}
                        @unknown default:break
                        }
                    }
                    if wide && !hiddenTools {
                        Button { addPage() } label: { Image(systemName:"plus").frame(width:40,height:44) }
                            .accessibilityLabel("Add page").disabled(!canAdd)
                            .keyboardShortcut("n",modifiers:[.command,.shift])
                    }
                    options(wide:wide)
                }
                .buttonStyle(.plain)
                .foregroundStyle(Color.pine)
                .font(.body.weight(.medium))
                .padding(.horizontal,wide ? 20 : 6)
                .frame(height:wide ? 64 : 48)
                if !wide && !hiddenTools {
                    palette.padding(.bottom,7)
                }
                Divider()
                if !desk.stored || !desk.message.isEmpty { Notice(desk:desk).padding(10) }
                if desk.book.savePaused { PausedSave(desk:desk).padding(.horizontal,12).padding(.vertical,6) }
                if pages.isEmpty && desk.book.pages.count >= 100 {
                    ContentUnavailableView {
                        Label("All pages are in Removed pages",systemImage:"doc.on.doc")
                    } description: {
                        Text("This notebook has reached 100 sheets. Restore a page or start another note.")
                    } actions: {
                        Button("Restore a page") { navigator = true }
                    }
                } else {
                    if previousView != nil {
                        WritingGuide(page:page,tools:tools,finish:toggleGuide)
                        Divider()
                    }
                    canvas
                }
            }
            .background(Color.paper.ignoresSafeArea())
        }
    }
    private var presenting:Bool {
        navigator || bookmarks || sharing || importingSheets || linkedTask != nil || arranging ||
        readingInk || colors || naming || addingText || oversizedText || previewText || desk.panel != nil
    }
    private var notebook:some View {
        writingSurface
        .focusedSceneValue(\.paperTools,presenting ? nil:tools)
        .ignoresSafeArea(.container,edges:.bottom)
        .onAppear { tools.restore(desk.book.preferences ?? PenPreferences()) }
        .onChange(of:tools.preferences) { _,value in
            desk.setPens(value,note:note,owner:desk.book.owner)
        }
        .alert("Try another stroke",isPresented:$tools.shapeUnavailable) {
            Button("OK") {}
        } message: { Text("Draw a larger stroke with no erased sections. The original is unchanged.") }
        .fullScreenCover(isPresented:$arranging) { ArrangePaper(desk:desk) }
        .sheet(isPresented:$readingInk) { InkSearch(desk:desk,note:note) }
        .sheet(item:$linkedTask) { item in
            NavigationStack {
                if let space=desk.space,!desk.locked,desk.book.selected==item.note {
                    TaskEditor(desk:desk,space:space,original:item)
                        .toolbar {ToolbarItem(placement:.cancellationAction) {Button("Cancel"){linkedTask=nil}}}
                } else {PrivacyCover()}
            }
            .accessibilityHidden(phase != .active)
            .overlay {if phase != .active {PrivacyCover()}}
        }
        .sheet(isPresented:$importingSheets) { ImportSheets(desk:desk,note:note) }
        .sheet(isPresented:$sharing) { SheetCopies(desk:desk,note:note,first:page.id) }
        .sheet(isPresented:$bookmarks) {
            BookmarkList(desk:desk,tools:tools,note:note)
        }
        .sheet(isPresented:$navigator) {
            PageNavigator(desk:desk,note:note,initial:initial)
        }
        .sheet(isPresented:$previewText) {
            NavigationStack {
                ScrollView {
                    ReadSections(sections:desk.book.visibleSections)
                        .frame(maxWidth:.infinity,alignment:.leading).padding(24)
                }
                .navigationTitle(desk.book.title.noteTitle).navigationBarTitleDisplayMode(.inline)
                .toolbar { Button("Done") { previewText = false } }
                .overlay { if phase != .active || desk.locked { PrivacyCover() } }
            }.presentationDetents([.medium,.large])
        }
    }
    private func addLabel() {
        guard desk.book.selected==note,!desk.locked,desk.book.canEdit else {return}
        let shown=page
        guard let sticker=SectionBlock.paperText(paperText,page:shown.id,among:desk.book.sections) else {
            oversizedText=true
            return
        }
        if desk.book.activePage==nil {desk.putPage(shown,in:note,position:tools.surface?.position)}
        desk.documentChange(desk.book.sections+[sticker],command:"insert")
        movingText=true
    }
    var body:some View {
        notebook
        .alert("Text on paper",isPresented:$addingText) {
            TextField("Text on paper",text:$paperText)
            Button("Add text",action:addLabel)
                .disabled(paperText.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty)
            Button("Cancel",role:.cancel) {}
        }
        .alert("This text won’t fit on one page.",isPresented:$oversizedText) {
            Button("Edit text"){addingText=true}
            Button("Cancel",role:.cancel){}
        } message:{Text("Split the text into smaller boxes or put it in the typed note.")}
        .alert("Note title",isPresented:$naming) {
            TextField("Untitled note",text:$caption)
            Button("Save") { desk.edit(title:caption.trimmingCharacters(in:.whitespacesAndNewlines)) }
                .disabled(caption.utf16.count > 200)
            Button("Cancel",role:.cancel) {}
        }
        .onChange(of:page.id) {previousView=nil}
        .onChange(of:desk.paperVisit?.id) {
            guard linkedArea != nil,desk.book.selected==note,let destination=desk.book.paperPosition else {return}
            previousView=nil
            tools.surface?.jump(to:destination)
        }
        .onChange(of:desk.book.activePage?.id) {
            if desk.book.activePage == nil && desk.book.pages.contains(where:{$0.id == initial.id}) {
                initial = desk.book.newSheet
                initial.rank = (desk.book.pages.last?.rank ?? -1)+1
            }
        }
    }

    private func toggleGuide() {
        if let previousView {
            tools.surface?.jump(to:previousView)
            self.previousView=nil
        } else {
            previousView=tools.surface?.magnifyWritingArea()
        }
    }

    private var linkedArea:CGRect? {
        desk.paperVisit?.area(owner:desk.book.owner,note:note,page:page)
    }
    private var canvas: some View {
        let shown = page
        let owner = desk.book.owner
        return PencilCanvas(page:shown,tools:tools,region:desk.book.region,labels:desk.book.sections.labels(on:shown.id),
                            photos:desk.photos,moving:movingText,highlight:linkedArea,position:desk.book.paperPosition,remember:{ position in
            desk.rememberPaper(position,note:note,page:shown.id,owner:owner)
        },move:{ value in
            guard desk.book.owner==owner,desk.book.selected==note,desk.book.activePage?.id==shown.id else { return }
            desk.documentChange(desk.book.sections.map{$0.key==value.key ? value:$0},command:"move")
        }) { data in
            var changed = desk.book.pages.first(where:{$0.id == shown.id}) ?? shown
            guard desk.book.owner == owner, desk.book.selected == note, !changed.removed,
                  (desk.book.activePage?.id ?? initial.id) == shown.id else { return }
            changed.drawing = data
            changed.preview = Data()
            desk.putPage(changed,in:note,position:tools.surface?.position)
        }
        .id(shown.id)
        .frame(maxWidth:.infinity,maxHeight:.infinity)
        .overlay(alignment:.topTrailing) {
            if linkedArea != nil {
                Button("Linked writing",systemImage:"xmark.circle.fill") {desk.paperVisit=nil}
                    .font(.footnote.weight(.medium)).buttonStyle(.bordered)
                    .background(.regularMaterial,in:Capsule())
                    .accessibilityLabel("Dismiss handwriting highlight")
                    .padding(10)
            }
        }
        .task(id:shown.stamp) {
            if shown.preview.isEmpty && desk.book.activePage != nil { desk.preparePage(shown,note:note) }
        }
    }

    private var undoRedo: some View {
        HStack(spacing:0) {
            Button { tools.surface?.undo() } label: {
                Image(systemName:"arrow.uturn.backward").frame(width:38,height:44)
            }.accessibilityLabel("Undo").disabled(!tools.canUndo).keyboardShortcut(WorkspaceKey.undo.binding)
            Button { tools.surface?.redo() } label: {
                Image(systemName:"arrow.uturn.forward").frame(width:38,height:44)
            }.accessibilityLabel("Redo").disabled(!tools.canRedo).keyboardShortcut(WorkspaceKey.redo.binding)
        }
    }

    private var palette: some View {
        HStack(spacing:1) {
            ForEach(InkTool.allCases,id:\.self) { tool in
                Button { tools.tool = tool } label: {
                    Image(systemName:tool.symbol)
                        .font(.system(size:18,weight:.medium))
                        .frame(minWidth:32,idealWidth:42,maxWidth:44,minHeight:40)
                        .foregroundStyle(tools.tool == tool ? .white : Color.primary)
                        .background(tools.tool == tool ? Color(red:0.13,green:0.345,blue:0.26) : .clear,in:Circle())
                        .contentShape(Rectangle())
                }
                .accessibilityLabel(tool.rawValue)
                .accessibilityAddTraits(tools.tool == tool ? .isSelected : [])
            }
            Divider().frame(height:20).padding(.horizontal,6)
            Button { colors = true } label: {
                HStack(spacing:8) {
                    Circle().fill(Color(uiColor:tools.chosen.ui)).frame(width:20,height:20)
                        .overlay(Circle().stroke(.primary.opacity(0.22),lineWidth:1))
                    Capsule().fill(Color.primary).frame(width:22,height:tools.width)
                }.padding(.horizontal,6).frame(height:40).contentShape(Rectangle())
            }.accessibilityLabel("Ink color and width")
                .accessibilityValue("\(tools.chosen.rawValue), \(tools.width.formatted()) points")
                .popover(isPresented:$colors) { inkOptions.presentationCompactAdaptation(.popover) }
            Button { tools.finger.toggle() } label: {
                Image(systemName:tools.finger ? "hand.draw.fill" : "hand.draw")
                    .font(.system(size:18)).frame(width:38,height:40)
                    .foregroundStyle(tools.finger ? Color.pine : .secondary)
                    .background(tools.finger ? Color.pine.opacity(0.11) : .clear,in:Circle())
            }
            .accessibilityLabel("Draw with finger")
            .accessibilityValue(tools.finger ? "On" : "Off")
            .accessibilityAddTraits(tools.finger ? .isSelected : [])
        }
        .buttonStyle(.plain)
        .padding(.vertical,3).padding(.horizontal,5)
        .frame(maxWidth:366)
        .background(Color.shelf,in:Capsule())
        .padding(.horizontal,4)
    }

    private var inkOptions: some View {
        VStack(alignment:.leading,spacing:10) {
            Text("Ink").font(.headline)
            HStack(spacing:2) {
                ForEach(InkColor.allCases,id:\.self) { ink in
                    Button { tools.pick(ink) } label: {
                        Circle().fill(Color(uiColor:ink.ui)).frame(width:23,height:23)
                            .overlay(Circle().stroke(.primary.opacity(0.2)))
                            .padding(4).overlay(Circle().stroke(tools.chosen == ink ? Color.pine : .clear,lineWidth:2))
                            .frame(width:38,height:42)
                    }.accessibilityLabel(ink.rawValue+" ink")
                        .accessibilityAddTraits(tools.chosen == ink ? .isSelected : [])
                }
            }
            Divider()
            Text("Stroke width").font(.subheadline.weight(.medium))
            HStack {
                ForEach([1.25,2.5,4.5,7.0],id:\.self) { value in
                    Button { tools.width = value } label: {
                        Capsule().fill(Color.primary).frame(width:32,height:value)
                            .frame(width:52,height:40)
                            .background(tools.width == value ? Color.pine.opacity(0.13) : .clear,in:RoundedRectangle(cornerRadius:10))
                    }.accessibilityLabel(value.formatted()+" points")
                        .accessibilityAddTraits(tools.width == value ? .isSelected : [])
                }
            }
            Divider()
            let saved=tools.favorites.contains(tools.preset)
            Button(saved ? "Remove from favorites" : "Save favorite pen",systemImage:saved ? "star.fill":"star") {
                var next=tools.preferences
                next.toggle(tools.preset)
                tools.favorites=next.favorites
            }.disabled(!tools.preset.valid || (!saved && tools.favorites.count>=6)).frame(minHeight:38)
            if tools.favorites.count>=6 && !saved {
                Text("Remove a favorite to add another.").font(.caption).foregroundStyle(.secondary)
            }
            if !tools.favorites.isEmpty {
                HStack(spacing:2) {
                    ForEach(tools.favorites,id:\.self) { pen in
                        Button {
                            tools.choose(pen)
                            colors=false
                        } label: {
                            Image(systemName:pen.tool.symbol)
                                .foregroundStyle(Color(uiColor:pen.color.ui))
                                .frame(width:38,height:38).background(Color.white,in:Circle())
                        }.accessibilityLabel(pen.name)
                    }
                }
            }
        }.buttonStyle(.plain).padding(20).frame(width:282)
    }

    private var canAdd: Bool { desk.stored && desk.book.pages.count + (pages.isEmpty ? 2 : 1) <= 100 }
    private func addPage() {
        guard canAdd else { return }
        let style = page.paper
        if pages.isEmpty { desk.putPage(initial,in:note,position:tools.surface?.position) }
        var next = InkPage()
        next.paper = style
        next.rank = (desk.book.pages.last?.rank ?? -1)+1
        desk.putPage(next,in:note)
    }
    private func nameNote() {
        caption = desk.book.title
        naming = true
    }
    private func options(wide:Bool) -> some View {
        Menu {
            Section(desk.book.region.label(desk.status)) {
                Button("My Notes",systemImage:"note.text") {desk.browseNotes()}
                    .accessibilityIdentifier("notes.fromPaper")
                Button("Rename note",systemImage:"pencil") { nameNote() }
                Button("Add text to paper",systemImage:"textformat") { paperText="";addingText=true }
                if let space=desk.space,desk.account?.library?.inkTasks==true,
                   desk.book.linkableSheets(note:note,space:space.id).contains(where:{$0.id==page.id && $0.stamp==page.stamp}) {
                    Button("Add task from page",systemImage:"checklist") {
                        let region=LectureValue.Region(page:page.id,stamp:page.stamp,x:0,y:0,width:1000,height:1000)
                        linkedTask=ProjectTask(note:note,ink:region)
                    }.disabled(desk.busy || !desk.stored)
                }
                if desk.space != nil {Button("Files & sources",systemImage:"paperclip") {desk.panel = .sources}}
                if !desk.book.sections.labels(on:page.id).isEmpty {
                    Button(movingText ? "Finish moving text":(desk.book.sections.labels(on:page.id).contains{$0.photoLink != nil} ? "Move text or photos":"Move text"),systemImage:"arrow.up.and.down.and.arrow.left.and.right") {
                        movingText.toggle()
                    }
                }
                if !desk.book.text.isEmpty || desk.book.sections.count>1 {
                    Button("View typed text",systemImage:"text.alignleft") { previewText = true }
                }
                Menu("Import & export",systemImage:"square.and.arrow.up.on.square") {
                    if !pages.isEmpty {
                        Button("Export pages",systemImage:"square.and.arrow.up") {sharing=true}
                    }
                    Button("Import editable pages",systemImage:"square.and.arrow.down") {importingSheets=true}
                        .disabled(!desk.stored || desk.busy || desk.book.needsRecovery)
                }
                Button(hiddenTools ? "Show tools" : "Hide tools",systemImage:"pencil.tip.crop.circle") { hiddenTools.toggle() }
            }
            Section {
                DrawingMenu(tools:tools,guiding:previousView != nil,toggleGuide:toggleGuide)
                if !pages.isEmpty {
                    Button("Arrange selection",systemImage:"square.dashed") {arranging=true}
                }
                if !pages.isEmpty || (desk.space != nil && !desk.book.needsRecovery) {
                    Button("Find handwriting",systemImage:"text.viewfinder") {readingInk=true}
                }
                if !pages.isEmpty {
                    Button("Bookmarks",systemImage:"bookmark") { bookmarks=true }
                }
                if !wide || hiddenTools {
                    Button("Add page",systemImage:"plus") { addPage() }.disabled(!canAdd)
                }
                if pages.count > 1 {
                    Button("Previous page",systemImage:"chevron.left") {
                        if index>0 { desk.showPage(pages[index-1]) }
                    }.disabled(index==0).keyboardShortcut(.leftArrow,modifiers:[.command,.option])
                    Button("Next page",systemImage:"chevron.right") {
                        if index+1<pages.count { desk.showPage(pages[index+1]) }
                    }.disabled(index+1>=pages.count).keyboardShortcut(.rightArrow,modifiers:[.command,.option])
                }
                Menu {
                    ForEach(Paper.allCases,id:\.self) { option in
                        Button {
                            var updated = page
                            updated.paper = option
                            updated.preview = Data()
                            desk.putPage(updated,in:note,position:tools.surface?.position)
                        } label: {
                            if page.paper == option { Label(LocalizedStringKey(option.title),systemImage:"checkmark") }
                            else { Text(LocalizedStringKey(option.title)) }
                        }
                    }
                    Menu("New notes on this device",systemImage:"doc.badge.plus") {
                        ForEach(Paper.allCases,id:\.self) { option in
                            Button {
                                desk.changeBook { $0.preferredPaper=option }
                            } label: {
                                if (desk.book.preferredPaper ?? .ruled)==option {
                                    Label(LocalizedStringKey(option.title),systemImage:"checkmark")
                                } else {Text(LocalizedStringKey(option.title))}
                            }
                        }
                    }
                } label: { Label("Paper",systemImage:"doc") }
                    .disabled(pages.isEmpty && desk.book.pages.count >= 100)
            }
            Section("Zoom · \(tools.zoom)%") {
                ControlGroup {
                    Button("Zoom out",systemImage:"minus.magnifyingglass") { tools.surface?.zoom(by:0.8) }
                    Button("Zoom in",systemImage:"plus.magnifyingglass") { tools.surface?.zoom(by:1.25) }
                }
                Button("Fit page",systemImage:"arrow.down.right.and.arrow.up.left") { tools.surface?.fit(full:true) }
                Button("Fit width",systemImage:"arrow.left.and.right") { tools.surface?.fit(full:false) }
            }
            Section {
                if let saved=desk.book.current {
                    Button("Switchbook",systemImage:"tablecells"){desk.openTools(space:saved.space,note:saved.id)}
                    Button("Ask Carry",systemImage:"bubble.left.and.text.bubble.right"){desk.showAsk(space:saved.space,note:saved.id)}
                }
                WindowMenu(desk:desk)
                Button("Keyboard shortcuts",systemImage:"keyboard"){desk.panel = .shortcuts}
                if desk.session == nil {
                    Button("Sign in",systemImage:"icloud"){desk.signIn()}
                } else {
                    if desk.selectedReview != nil {
                        Button("Review changes",systemImage:"arrow.triangle.branch") { desk.reviewsID = nil; desk.panel = .review }
                    }
                    Button("Refresh workspace",systemImage:"arrow.clockwise") { Task { await desk.refresh() } }
                }
            }
        } label: {
            Image(systemName:"ellipsis.circle").frame(width:42,height:44).font(.title3)
        }.accessibilityLabel("Paper and options").accessibilityValue("\(tools.zoom)% zoom")
    }
}

enum PrintPaper:String,Identifiable,CaseIterable,Codable {
    case original="Original",a4="A4",a5="A5",letter="US Letter"
    var id:String {rawValue}
    var size:CGSize {
        let mm=CGFloat(72)/25.4
        switch self {
        case .original:return InkPage.size
        case .a4:return CGSize(width:210*mm,height:297*mm)
        case .a5:return CGSize(width:148*mm,height:210*mm)
        case .letter:return CGSize(width:612,height:792)
        }
    }
    var placement:CGAffineTransform {
        let original=InkPage.size
        let scale=min(size.width/original.width,size.height/original.height)
        return CGAffineTransform(a:scale,b:0,c:0,d:scale,tx:(size.width-original.width*scale)/2,
                                 ty:(size.height-original.height*scale)/2)
    }
}

struct PaperExport: Transferable {
    let pages: [InkPage]
    var sections:[SectionBlock]=[]
    var photos:[String:Data]=[:]
    var guides=true
    var overlays=true
    var printPaper=PrintPaper.original
    private func draw(_ page:InkPage, in rect:CGRect) throws {
        try page.render(scale:2,guides:guides).draw(in:rect)
        guard overlays else {return}
        for label in sections.labels(on:page.id) {
            if let link=label.photoLink {
                guard let data=photos[link.id],let image=UIImage(data:data) else {throw CarryIssue.ink}
                label.paintLabel(at:label.paperFrame,images:[link.id:image])
            } else {
                guard !label.needsPaperFit else {throw SheetFileError.label}
                label.paintLabel(at:label.paperFrame)
            }
        }
    }
    func png() throws -> Data {
        let visible=pages.filter{!$0.removed}
        guard visible.count==1,let page=visible.first else {throw CarryIssue.ink}
        let rect=CGRect(origin:.zero,size:InkPage.size)
        let format=UIGraphicsImageRendererFormat()
        format.scale=2
        format.opaque=true
        var failure:Error?
        let data=UIGraphicsImageRenderer(bounds:rect,format:format).pngData { _ in
            do {try draw(page,in:rect)} catch {failure=error}
        }
        if let failure {throw failure}
        return data
    }
    static var transferRepresentation: some TransferRepresentation {
        DataRepresentation(exportedContentType:.pdf) { item in try item.document() }
            .suggestedFileName("Handwritten pages.pdf")
    }
    func document() throws -> Data {
            guard pages.contains(where:{!$0.removed}) else { throw CarryIssue.ink }
            let rect = CGRect(origin:.zero,size:InkPage.size)
            var issue: Error?
            let paper=CGRect(origin:.zero,size:printPaper.size)
            let data = UIGraphicsPDFRenderer(bounds:paper).pdfData { context in
                for page in pages where !page.removed {
                    if Task.isCancelled {issue=CancellationError();return}
                    context.beginPage()
                    context.cgContext.setFillColor(UIColor.white.cgColor)
                    context.cgContext.fill(paper)
                    context.cgContext.saveGState()
                    defer {context.cgContext.restoreGState()}
                    context.cgContext.concatenate(printPaper.placement)
                    do { try autoreleasepool { try draw(page,in:rect) } }
                    catch { issue = error; return }
                }
            }
            if let issue { throw issue }
            return data
    }
}
