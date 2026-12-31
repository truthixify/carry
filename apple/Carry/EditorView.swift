import SwiftUI

struct EditorView: View {
    @Bindable var desk: Desk
    @Environment(\.horizontalSizeClass) private var width
    @State private var confirmDiscard = false
    @FocusState private var titleFocused: Bool
    private var local: Draft? { desk.book.local }
    private var current: Note? { desk.book.current }

    var body: some View {
        VStack(alignment:.leading,spacing:8) {
            Notice(desk:desk)
            if desk.competitor != nil {
                Button {desk.panel = .windowDrafts} label:{
                    Label("Another window has an unsaved version. Compare drafts.",systemImage:"macwindow.on.rectangle")
                        .font(.footnote).multilineTextAlignment(.leading)
                }.disabled(!desk.stored)
            }
            if desk.book.savePaused { PausedSave(desk:desk) }
            if let id = desk.book.selected, desk.book.canEdit {
                HStack {
                    Button {
                        if let space=desk.space,!space.isDefaultNotes {desk.browseNotes(in:space)}
                        else {desk.browseNotes()}
                    } label:{
                        if let space=desk.space,!space.isDefaultNotes {
                            Label(space.display(in:desk.account?.spaces ?? []),systemImage:"folder").lineLimit(1)
                        } else {
                            Label("My Notes",systemImage:"note.text").lineLimit(1)
                        }
                    }.frame(minHeight:44).accessibilityIdentifier("notes.location")
                    Spacer()
                    Button {
                        UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder),to:nil,from:nil,for:nil)
                        desk.setDocument(true)
                    } label: {
                        Label("Edit document",systemImage:"textformat").labelStyle(.iconOnly)
                    }.frame(minWidth:40,minHeight:40).accessibilityLabel("Edit document")
                    Button {
                        UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder),to:nil,from:nil,for:nil)
                        desk.setWriting(true)
                    } label: {
                        Label("Write",systemImage:"pencil.tip")
                    }.buttonStyle(.bordered).keyboardShortcut(WorkspaceKey.write.binding)
                    if desk.selectedReview != nil {
                        Button("Review",systemImage:"arrow.triangle.branch") { desk.reviewsID = nil; desk.panel = .review }
                    }
                }.foregroundStyle(Color.pine).font(.subheadline.weight(.medium))
                TextField("Untitled note",text:Binding(get:{desk.book.title},set:{desk.edit(title:$0)}),axis:.vertical)
                    .font(.system(.largeTitle,design:.serif,weight:.semibold))
                    .accessibilityLabel("Note title").accessibilityIdentifier("Note title")
                    .lineLimit(1...3).focused($titleFocused).id("title-"+id)
                if desk.book.needsRecovery {
                    Text("This note moved or is no longer available. The original draft stays here.").font(.footnote)
                    Button("Recover as a copy") { desk.recoverCopy() }.disabled(!desk.stored)
                } else if let draft = local, draft.write.base > 0, draft.write.base != current?.revision {
                    Label("This note changed elsewhere. Save to compare both versions.",systemImage:"arrow.triangle.branch")
                        .font(.footnote).foregroundStyle(.secondary)
                }
                if desk.book.visibleSections.count>1 {
                    Button("View all \(desk.book.visibleSections.count) sections",systemImage:"doc.text") {desk.setDocument(true)}
                        .font(.subheadline.weight(.medium)).accessibilityIdentifier("View full document")
                }
                ZStack(alignment:.topLeading) {
                    if desk.book.text.isEmpty {
                        Text("Start writing…").font(.body).foregroundStyle(.secondary)
                            .accessibilityHidden(true).allowsHitTesting(false)
                    }
                    NoteText(desk:desk,id:id).id(id)
                }.frame(maxHeight:.infinity)
                if !desk.book.visiblePages.isEmpty {
                    ScrollView(.horizontal) {
                        HStack {
                            ForEach(Array(desk.book.visiblePages.enumerated()),id:\.element.id) { index,page in
                                Button { desk.showPage(page) } label: {
                                    HStack {
                                        PagePreview(page:page,sections:desk.book.sections,photos:desk.photos).frame(width:35)
                                        Text(page.label.isEmpty ? "Page \(index+1)" : page.label).font(.caption)
                                    }.padding(5).background(Color.shelf,in:RoundedRectangle(cornerRadius:6))
                                }
                            }
                        }
                    }
                }
                Divider()
                ViewThatFits(in:.horizontal) {
                    HStack { status; Spacer(); action }
                    VStack(alignment:.leading,spacing:10) { status; action }
                }
            } else if desk.book.selected != nil && current==nil && local==nil && desk.session != nil {
                ContentUnavailableView {
                    Label("Note unavailable",systemImage:"doc.badge.ellipsis")
                } description:{Text("This note moved or was removed. Choose another note or check the original project.")}
                  actions:{
                      if !desk.places.isEmpty {Button("Saved places"){desk.panel = .places}}
                      Button("Projects"){desk.panel = .projects}
                      Button("Archive & Trash"){desk.panel = .archive}
                  }
            } else if current != nil {
                ContentUnavailableView("Read in a newer app",systemImage:"doc",description:Text("Carry has kept every block in this note."))
            } else {
                ContentUnavailableView {
                    Label("Your notes",systemImage:"square.and.pencil")
                } description: {
                    Text("Write something here and pick it up on another device.")
                } actions: {
                    Button("Write a note") { desk.new() }.buttonStyle(.borderedProminent).controlSize(.large)
                    if desk.session==nil {Button("Sign in"){desk.signIn()}}
                }
            }
        }
        .padding(.horizontal,22).padding(.top,8).padding(.bottom,8)
        .frame(maxWidth:810,maxHeight:.infinity).frame(maxWidth:.infinity)
        .background(Color.paper.ignoresSafeArea())
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItemGroup(placement:.topBarTrailing) {
                if desk.account != nil {
                    Button("Account & devices",systemImage:"person.crop.circle") {desk.panel = .account}
                        .accessibilityIdentifier("Account & devices")
                }
                Button("New note",systemImage:"square.and.pencil") { desk.new() }.disabled(!desk.stored)
                if UIDevice.current.userInterfaceIdiom == .pad && width == .regular {
                    Button("Study beside note",systemImage:"rectangle.split.2x1") {
                        if desk.book.studyPane.visible && !desk.book.studyPane.inspectorOpen {desk.hideSource()} else {desk.showSource()}
                    }.keyboardShortcut(WorkspaceKey.sideBySide.binding).disabled(desk.book.studyScope==nil)
                }
                Menu {
                    WindowMenu(desk:desk)
                    if UIDevice.current.userInterfaceIdiom == .pad,desk.book.studyScope != nil {
                        Button("Note inspector",systemImage:"sidebar.right") {desk.toggleInspector()}
                            .disabled(!desk.stored || desk.book.selected==nil)
                    }
                    Button("Keyboard shortcuts",systemImage:"keyboard"){desk.panel = .shortcuts}
                    Button("Reference",systemImage:"book.pages"){desk.panel = .study}.disabled(desk.book.studyScope==nil)
                    if desk.session != nil {
                        if desk.space != nil { Button("Files & sources",systemImage:"paperclip") {desk.panel = .sources} }
                        if desk.schedule != nil {Button("Work sessions",systemImage:"calendar.badge.clock"){desk.sessions()}}
                        Button("Review & alerts",systemImage:"tray") {desk.inbox()}
                        if let current {
                            Button("History",systemImage:"clock.arrow.circlepath") {
                                Task { await desk.perform(Call(action:"history",note:current.id)) }
                            }
                        }
                        if let current {
                            Button("Ask Carry",systemImage:"bubble.left.and.text.bubble.right") {
                                UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder),to:nil,from:nil,for:nil)
                                desk.showAsk(space:current.space,note:current.id)
                            }.accessibilityIdentifier("note.ask")
                        }
                        if let current,local==nil {
                            if current.blocks.contains(where:{$0.kind=="text" && !$0.bodyText.isEmpty}) {
                                Button("Voice answers for this note",systemImage:"waveform"){
                                    desk.showVoice(note:current.id,space:current.space)
                                }
                            }
                            Button("Spare Five",systemImage:"hourglass"){desk.panel = .spare}
                            Button("Switchbook",systemImage:"tablecells"){desk.openTools(space:current.space,note:current.id)}
                        }
                        Button("Refresh workspace",systemImage:"arrow.clockwise") { Task { await desk.refresh() } }
                        Button("Quick capture",systemImage:"tray.and.arrow.down"){desk.panel = .clips}
                        Button("Search workspace",systemImage:"magnifyingglass"){desk.panel = .search}
                        if !desk.places.isEmpty {Button("Saved places",systemImage:"bookmark"){desk.panel = .places}}
                        Button("Projects",systemImage:"folder") { desk.panel = .projects }
                        Button("Sharing",systemImage:"person.2") {desk.panel = .sharing}
                        if let link=desk.book.noteLink {
                            ShareLink(item:link){ Label("Link for my devices",systemImage:"link") }
                        }
                        if current != nil && local==nil {
                            Button("Save my place",systemImage:"bookmark.fill"){desk.panel = .savePlace}
                            Button("Feedback & sharing",systemImage:"text.bubble") {desk.panel = .feedback}
                        }
                        Button("Import & export",systemImage:"arrow.left.arrow.right") {desk.panel = .portable}
                        Button("Archive & Trash",systemImage:"archivebox") { desk.panel = .archive }
                        if current != nil && local==nil {
                            Button("Organize note",systemImage:"tag") {desk.panel = .filing}
                        }
                    }
                    if desk.session==nil {
                        Button("Find on this device",systemImage:"magnifyingglass") {desk.panel = .search}
                            .accessibilityIdentifier("device-search.show")
                    }
                    if !desk.isEmpty {
                        ShareLink(item:desk.book.sharedText) {
                            Label("Share text",systemImage:"square.and.arrow.up")
                        }
                    }
                    if let local, local.pending == nil, desk.stored {
                        Button("Discard draft",systemImage:"trash",role:.destructive) { confirmDiscard = true }
                    }
                } label: { Image(systemName:"ellipsis.circle") }.accessibilityLabel("Note options")
            }
            ToolbarItemGroup(placement:.keyboard) {
                Spacer()
                Button("Done") { UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder),to:nil,from:nil,for:nil) }
            }
        }
        .confirmationDialog("Discard this device’s draft?",isPresented:$confirmDiscard,titleVisibility:.visible) {
            Button("Discard draft",role:.destructive) { desk.discard() }
        } message: {
            Text("Any version already accepted by Carry will stay in your workspace.")
        }
    }

    private var status: some View {
        // Avoid adding and removing toolbar items while a user opens Note options.
        Label {
            Text(desk.book.region.label(desk.status))
        } icon:{
            if desk.busy && desk.stored {ProgressView().controlSize(.mini)}
            else {Image(systemName:!desk.stored ? "exclamationmark.triangle" : local == nil ? "checkmark.circle" : "internaldrive")}
        }
            .foregroundStyle(.secondary).font(.caption).fixedSize(horizontal:true,vertical:false)
            .accessibilityElement(children:.ignore)
            .accessibilityLabel(desk.book.region.label(desk.status))
            .accessibilityIdentifier("Save status")
    }

    @ViewBuilder private var action: some View {
        if desk.session == nil {
            Button("Sign in"){desk.signIn()}.buttonStyle(.bordered).disabled(desk.busy || !desk.stored)
        } else if desk.book.savePaused {
            EmptyView()
        } else if local != nil {
            Button(LocalizedStringKey(desk.saveAction)) {
                Task { await desk.save() }
            }.buttonStyle(.borderedProminent).keyboardShortcut(WorkspaceKey.save.binding)
                .disabled(desk.busy || !desk.stored || (desk.isEmpty && local?.pending == nil && local?.write.base == 0))
        } else {
            Button("Refresh",systemImage:"arrow.clockwise") { Task { await desk.refresh() } }.disabled(desk.busy)
        }
    }
}

struct PausedSave: View {
    let desk: Desk
    @State private var discardOperation: String?

    var body: some View {
        VStack(alignment:.leading,spacing:4) {
            Text("A save from your last sign-in is paused. Resume sends the original edit. Later changes stay here until you save again.")
                .font(.footnote).foregroundStyle(.secondary)
            HStack {
                Button("Resume save") { Task { await desk.save() } }
                    .buttonStyle(.borderedProminent).keyboardShortcut(WorkspaceKey.save.binding)
                Button("Discard local draft",role:.destructive) {
                    discardOperation = desk.book.local?.pending?.operation
                }.buttonStyle(.bordered)
            }
            .font(.subheadline)
            .disabled(desk.busy || !desk.stored)
        }
        .frame(maxWidth:.infinity,alignment:.leading)
        .confirmationDialog("Discard this device’s draft?",isPresented:Binding(
            get:{discardOperation != nil},set:{if !$0 { discardOperation = nil }}
        ),titleVisibility:.visible,presenting:discardOperation) { operation in
            Button("Discard draft",role:.destructive) {
                if desk.book.savePaused, desk.book.local?.pending?.operation == operation { desk.discard() }
            }
            Button("Cancel",role:.cancel) {}
        } message: { _ in
            Text("This removes the queued save and any later changes on this device. Anything Carry has already received stays in the workspace.")
        }
    }
}

// UIKit exposes selection ranges on all supported iOS versions.
struct NoteText: UIViewRepresentable {
    let desk: Desk
    let id: String
    func makeCoordinator() -> Coordinator { Coordinator(self) }
    func makeUIView(context:Context) -> ParagraphViewport {
        let view = ParagraphViewport()
        desk.draftEditor=view
        if desk.pendingEditorFocus != nil {DispatchQueue.main.async {desk.finishEditorFocus()}}
        view.backgroundColor = .clear
        view.font = .preferredFont(forTextStyle:.body)
        view.adjustsFontForContentSizeCategory = true
        view.textContainerInset = .zero
        view.textContainer.lineFragmentPadding = 0
        view.keyboardDismissMode = .interactive
        view.inputAccessoryView=context.coordinator.typingTools(for:view)
        view.accessibilityLabel = desk.book.region.label("Note text")
        view.accessibilityIdentifier = "Note text"
        let coordinator=context.coordinator
        view.load(desk.book.text,selection:desk.book.selection,at:desk.book.readingLine)
        view.onRest={ [weak coordinator,weak view] line in
            if let view {coordinator?.remember(line,in:view)}
        }
        view.delegate = coordinator
        view.setContentCompressionResistancePriority(.defaultLow,for:.horizontal)
        return view
    }
    func updateUIView(_ view:ParagraphViewport,context:Context) {
        context.coordinator.parent = self
        view.accessibilityLabel=desk.book.region.label("Note text")
        guard view.markedTextRange == nil, desk.book.selected == id, view.text != desk.book.text else { return }
        view.delegate = nil
        view.load(desk.book.text,selection:desk.book.selection,at:desk.book.readingLine)
        view.delegate = context.coordinator
    }
    final class Coordinator: NSObject, UITextViewDelegate {
        var parent: NoteText
        init(_ value:NoteText) { parent = value }
        private weak var editor:UITextView?
        func typingTools(for view:UITextView)->UIToolbar {
            editor=view
            let bar=UIToolbar()
            func button(_ title:String,_ symbol:String,_ action:Selector)->UIBarButtonItem {
                let item=UIBarButtonItem(image:UIImage(systemName:symbol),style:.plain,target:self,action:action)
                item.accessibilityLabel=title
                item.width=43
                return item
            }
            bar.items=[
                button("Undo typing","arrow.uturn.backward",#selector(undoEdit)),
                button("Redo typing","arrow.uturn.forward",#selector(redoEdit)),
                button("Format document","textformat",#selector(formatDocument)),
                button("Open paper","pencil.tip",#selector(openPaper)),
                UIBarButtonItem.flexibleSpace(),
                UIBarButtonItem(title:"Done",style:.done,target:self,action:#selector(endEditing))
            ]
            bar.sizeToFit()
            return bar
        }
        @objc private func undoEdit(){editor?.undoManager?.undo()}
        @objc private func redoEdit(){editor?.undoManager?.redo()}
        @objc private func endEditing(){editor?.resignFirstResponder()}
        @objc private func formatDocument() {
            guard parent.desk.book.selected==parent.id else {return}
            endEditing()
            parent.desk.setDocument(true)
        }
        @objc private func openPaper() {
            guard parent.desk.book.selected==parent.id else {return}
            endEditing()
            parent.desk.setWriting(true)
        }
        func remember(_ line:ReadingLine,in view:ParagraphViewport) {
            let desk=parent.desk
            guard desk.draftEditor===view,!desk.locked,desk.stored,desk.session?.expired != true,
                  desk.book.selected==parent.id,desk.book.text==view.text,
                  desk.book.selection.range(in:view.text)==view.selectedRange,
                  desk.book.readingLine != line else {return}
            desk.changeBook(clearMessage:false) {$0.rememberLine(line)}
        }
        func scrollViewDidScroll(_ scrollView:UIScrollView) {
            (scrollView as? ParagraphViewport)?.didScroll()
        }
        func scrollViewDidEndDragging(_ scrollView:UIScrollView,willDecelerate decelerate:Bool) {
            if !decelerate {(scrollView as? ParagraphViewport)?.settle()}
        }
        func scrollViewDidEndDecelerating(_ scrollView:UIScrollView) {
            (scrollView as? ParagraphViewport)?.settle()
        }
        func scrollViewDidScrollToTop(_ scrollView:UIScrollView) {
            (scrollView as? ParagraphViewport)?.settle()
        }
        func textViewDidChange(_ textView:UITextView) {
            (textView as? ParagraphViewport)?.cursorMoved()
            guard parent.desk.book.selected == parent.id else { return }
            let range=textView.selectedRange
            let mark=range.location==NSNotFound ? nil:Selection(start:range.location,length:range.length)
            parent.desk.edit(text:textView.text,selection:mark)
        }
        func textViewDidChangeSelection(_ textView:UITextView) {
            let range = textView.selectedRange
            if range.location != NSNotFound,parent.desk.book.text==textView.text {
                let selection=Selection(start:range.location,length:range.length)
                if parent.desk.book.selection != selection {(textView as? ParagraphViewport)?.cursorMoved()}
                parent.desk.remember(selection,of:parent.id)
            }
        }
    }
}
