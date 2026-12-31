import SwiftUI

struct DocumentView:View {
    @Bindable var desk:Desk
    let note:String
    @State private var active:String?
    @State private var focus:String?
    @State private var selection=Selection()
    @State private var entry:SectionEntry?
    @State private var reattaching:String?
    @State private var jump:String?
    @State private var anchor:SectionBlock?
    @Environment(\.horizontalSizeClass) private var width
    private var sections:[SectionBlock] {desk.book.sections}
    private var paragraph:SectionBlock? {sections.first{$0.key==active && $0.kind=="text"}}
    private var hasSelection:Bool {paragraph.map{selection.range(in:$0.bodyText).length>0} ?? false}
    private var draft:Draft? {desk.book.local}
    private var previous:SectionCursor? {desk.book.documentCursor?[note]}

    var body:some View {
        NavigationStack {
            VStack(spacing:0) {
                if !desk.message.isEmpty || !desk.stored {Notice(desk:desk).padding(.horizontal)}
                if desk.book.savePaused {PausedSave(desk:desk).padding(.horizontal)}
                if let key=reattaching,sections.contains(where:{$0.key==key}) {
                    HStack {
                        Text("Select a passage to reattach.").font(.callout)
                        Spacer()
                        Button("Attach") {reattach(key)}.disabled(!hasSelection)
                        Button("Cancel"){reattaching=nil}
                    }.padding().background(Color.shelf)
                }
                toolbar
                Divider()
                content
            }
            .background(Color.paper.ignoresSafeArea())
            .navigationTitle(desk.book.title.noteTitle)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement:.topBarLeading) {
                    Button("Back",systemImage:"chevron.left") {
                        resign()
                        desk.setDocument(false)
                    }.accessibilityLabel("Back to note")
                }
                ToolbarItemGroup(placement:.topBarTrailing) {
                    if desk.session != nil {
                        Menu("Places",systemImage:"bookmark") {
                            Button("My Notes",systemImage:"note.text"){resign();desk.browseNotes()}
                            if draft==nil && desk.book.current != nil {
                                Button("Save my place") {resign();desk.panel = .savePlace}
                            }
                            if !desk.places.isEmpty {Button("Saved places"){resign();desk.panel = .places}}
                            if draft==nil,let note=desk.book.current {
                                Button("Lost Here",systemImage:"bookmark.circle"){resign();desk.instantMoment(note)}
                            }
                            if let saved=desk.book.current {
                                Button("Switchbook",systemImage:"tablecells"){resign();desk.openTools(space:saved.space,note:saved.id)}
                                Button("Ask Carry",systemImage:"bubble.left.and.text.bubble.right"){resign();desk.showAsk(space:saved.space,note:saved.id)}
                            }
                            Button("Voice answer",systemImage:"waveform"){resign();desk.showVoice(note:desk.book.current?.id)}
                            Button("Search workspace"){resign();desk.panel = .search}
                        }
                    } else {
                        Button("Find on this device",systemImage:"magnifyingglass"){resign();desk.panel = .search}
                    }
                    if desk.selectedReview != nil {
                        Button("Review",systemImage:"arrow.triangle.branch") {desk.reviewsID=nil;desk.panel = .review}
                    }
                    if let current=desk.book.current {
                        Button("History",systemImage:"clock.arrow.circlepath") {
                            resign()
                            Task {await desk.perform(Call(action:"history",note:current.id))}
                        }.disabled(desk.busy)
                    }
                    if desk.session != nil && draft != nil && !desk.book.savePaused {
                        Button { Task {await desk.save()} } label:{Text(desk.saveAction=="Retry save" ? "Retry":"Save")}
                            .disabled(!desk.stored || desk.busy || desk.book.needsRecovery || (desk.isEmpty && draft?.write.base==0))
                            .keyboardShortcut(WorkspaceKey.save.binding).accessibilityLabel(desk.saveAction)
                    }
                }
                ToolbarItemGroup(placement:.keyboard) {
                    if hasSelection { Button("Question") { open(.question) } }
                    Spacer()
                    Button("Done") {resign()}
                }
            }
        }
        .sheet(item:$entry) { form in
            SectionForm(desk:desk,form:form,account:desk.account,space:desk.space,current:note) { block in
                if let target=anchor {
                    guard let latest=paragraph,latest==target,let value=anchored(block,at:latest) else {
                        desk.message="The passage changed. Select it again."
                        return
                    }
                    insert(value,command:"annotate")
                } else {insert(block)}
            }
        }
    }

    private var toolbar:some View {
        HStack(spacing:0) {
            Menu {
                Button("Paragraph",systemImage:"text.alignleft") {insert(.block("text",text:""))}
                Button("Heading",systemImage:"textformat.size.larger") {insert(.block("text",text:"").setting("style",.string("heading")))}
                Button("List",systemImage:"list.bullet") {
                    insert(.block("list").setting("ordered",.bool(false)).setting("items",.strings([""])))
                }
                Button("Table",systemImage:"tablecells") {
                    insert(.block("table").setting("rows",.list([.strings(["",""]),.strings(["",""])])))
                }
                Button("Link",systemImage:"link") { open(.link) }
                Button("Tag",systemImage:"number") { open(.tag) }
                Button("Write on paper",systemImage:"pencil.tip") {resign();desk.setDocument(false);desk.setWriting(true)}
            } label: {Image(systemName:"plus.circle").frame(width:44,height:44)}.accessibilityLabel("Insert section")
            Menu {
                ForEach(["paragraph","heading","subheading","quote"],id:\.self) { style in
                    Button(style.capitalized) {
                        if let paragraph { replace(paragraph.setting("style",.string(style)),command:"format") }
                    }
                }
                Divider()
                ForEach(["bold","italic","underline","highlight","code"],id:\.self) { style in
                    Button(style.capitalized) { mark(style) }.disabled(!hasSelection)
                }
            } label: {Image(systemName:"textformat").frame(width:44,height:44)}
            .accessibilityLabel("Format selection").disabled(paragraph==nil)
            Menu {
                Button("Question",systemImage:"questionmark.bubble"){open(.question)}
                Button("Comment",systemImage:"text.bubble"){open(.comment)}
                Button("Citation",systemImage:"quote.bubble"){open(.citation)}
            } label: {Image(systemName:"bubble.left.and.text.bubble.right").frame(width:44,height:44)}
            .accessibilityLabel("Annotate selection").disabled(!hasSelection)
            Button {split()} label:{Image(systemName:"scissors").frame(width:44,height:44)}
                .accessibilityLabel("Split paragraph").disabled(paragraph==nil).keyboardShortcut(WorkspaceKey.split.binding)
            Spacer()
            Button {if let edit=draft?.undo?.last {apply(edit,"undo")}} label:{Image(systemName:"arrow.uturn.backward").frame(width:44,height:44)}
                .accessibilityLabel("Undo section edit").disabled(draft?.undo?.last==nil)
            Button {if let edit=draft?.redo?.last {apply(edit,"redo")}} label:{Image(systemName:"arrow.uturn.forward").frame(width:44,height:44)}
                .accessibilityLabel("Redo section edit").disabled(draft?.redo?.last==nil)
        }
        .padding(.horizontal,width == .regular ? 24:10).frame(maxWidth:848)
    }

    private var content:some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment:.leading,spacing:14) {
                    Text(desk.status).font(.caption).foregroundStyle(.secondary).accessibilityIdentifier("Document save status")
                    let list=desk.book.visibleSections
                    ForEach(list,id:\.key) { item in row(item,list:list).id(item.key) }
                    Button("Add paragraph",systemImage:"plus") {insert(.block("text",text:""),end:true)}
                        .font(.subheadline.weight(.medium)).padding(.vertical,14)
                }.padding(.vertical,20).padding(.horizontal,width == .regular ? 28:18)
                    .frame(maxWidth:820,alignment:.leading).frame(maxWidth:.infinity)
            }.scrollDismissesKeyboard(.interactively)
            .onAppear {
                if let previous,desk.book.visibleSections.contains(where:{$0.key==previous.block}) {
                    active=previous.block
                    selection=previous.selection
                    proxy.scrollTo(previous.block,anchor:.center)
                } else {active=sections.first(where:{$0.kind=="text"})?.key}
            }
            .onChange(of:desk.jumpID,initial:true) {
                guard desk.jumpID != nil,let previous,desk.book.selected==note else {return}
                active=previous.block;selection=previous.selection;focus=previous.block
                proxy.scrollTo(previous.block,anchor:.center)
                desk.jumpID=nil
            }
            .onChange(of:jump) {
                if let jump {proxy.scrollTo(jump,anchor:.center);self.jump=nil}
            }
        }
    }

    private func row(_ item:SectionBlock,list:[SectionBlock]) -> some View {
        let index=list.firstIndex(where:{$0.key==item.key}) ?? 0
        return HStack(alignment:.top,spacing:3) {
            Group {
                if item.kind=="text" {
                    ParagraphEditor(block:item,selection:active==item.key ? selection:draft?.sectionSelection?[item.key],focus:focus,
                        update:{value,command,mark in replace(value,command:command,mark:mark)},
                        select:{range in select(item.key,range)},focused:{focus=nil})
                    .overlay(alignment:.leading) {
                        if item.bodyText.isEmpty {
                            Text(item.style.capitalized).foregroundStyle(.tertiary).allowsHitTesting(false).accessibilityHidden(true)
                        }
                    }
                } else {
                    SectionFields(item:item,desk:desk,edit:{value,command in active=item.key;replace(value,command:command)},
                                  attach:{active=nil;selection=Selection();reattaching=item.key})
                }
            }.frame(maxWidth:.infinity,alignment:.leading)
            Menu {
                if let region=InkRegion(block:item) {
                    if desk.canReadHandwriting,desk.book.visiblePages.contains(where:region.matches) {
                        Button("Show original writing",systemImage:"pencil.tip") {
                            resign()
                            desk.showOriginalWriting(region,from:note)
                        }.disabled(!desk.stored)
                    } else {
                        Label("Original writing changed or removed",systemImage:"exclamationmark.triangle")
                    }
                }
                if item["pdfCitation"] != nil || desk.book.study?.citations[item.key] != nil {
                    if desk.book.selected==note,desk.book.pdfCitation(for:item.key) != nil {
                        Button("Open cited page",systemImage:"book"){resign();desk.followQuote(item.key)}
                            .disabled(!desk.stored)
                    } else {
                        Label("Cited PDF unavailable",systemImage:"exclamationmark.triangle")
                    }
                }
                Button("Move up",systemImage:"arrow.up") {move(item,-1)}.disabled(index==0)
                Button("Move down",systemImage:"arrow.down") {move(item,1)}.disabled(index+1>=list.count)
                if item.kind=="text" && index>0 && list[index-1].kind=="text" {
                    Button("Join previous paragraph",systemImage:"arrow.up.to.line") {join(item)}
                }
                if item.kind=="annotation",item["unverified"] != .bool(true),let revision=item["revision"]?.integer,revision<=(desk.book.current?.revision ?? 0) {
                    Button("Read source revision",systemImage:"clock") {source(revision)}
                }
                Button("Insert paragraph below",systemImage:"plus") {active=item.key;insert(.block("text",text:""))}
                if item.supported {
                    Button("Delete section",systemImage:"trash",role:.destructive) {
                        apply(sections.filter{$0.key != item.key},"delete")
                    }.disabled(item.kind=="text" && list.filter{$0.kind=="text"}.count<=1)
                }
            } label:{Image(systemName:"ellipsis").frame(width:40,height:44).contentShape(Rectangle())}
                .foregroundStyle(active==item.key ? Color.pine:Color.secondary)
                .accessibilityLabel("Section \(index+1) options")
        }.padding(.leading,10).overlay(alignment:.leading) {
            if active==item.key || item.style=="quote" {
                Capsule().fill(Color.pine.opacity(item.style=="quote" ? 0.56:0.23)).frame(width:2).padding(.vertical,6)
            }
        }
    }

    private func resign() {
        UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder),to:nil,from:nil,for:nil)
    }
    private func apply(_ value:[SectionBlock],_ command:String,typing:String?=nil,cursor:SectionCursor?=nil) {
        guard note==desk.book.selected else {return}
        desk.documentChange(value,command:command,typing:typing,cursor:cursor)
    }
    private func select(_ key:String,_ range:Selection) {
        guard note==desk.book.selected else {return}
        active=key
        selection=range
        desk.rememberSection(key,selection:range)
    }
    private func replace(_ value:SectionBlock,command:String,mark:Selection?=nil) {
        let current=sections
        guard note==desk.book.selected,let index=current.firstIndex(where:{$0.key==value.key}) else {return}
        if current[index]==value {
            if let mark {select(value.key,mark)}
            return
        }
        var next=current
        next[index]=value
        if let mark {active=value.key;selection=mark}
        apply(next,command,typing:command=="edit" ? value.key:nil,
              cursor:mark.map{SectionCursor(block:value.key,selection:$0)})
    }
    private func mark(_ style:String) {
        guard let paragraph,let marked=paragraph.toggleMark(style,selection.range(in:paragraph.bodyText)) else {return}
        replace(marked,command:"format")
    }
    private func open(_ form:SectionEntry) {anchor=form.annotation ? paragraph:nil;entry=form}
    private func anchored(_ value:SectionBlock,at target:SectionBlock) -> SectionBlock? {
        let base=draft?.write.base ?? desk.book.current?.revision ?? 0
        let saved=desk.book.current
        let same=base>0 && saved?.revision==base && saved?.blocks.contains(target)==true
        return target.anchoring(value,selection:selection,revision:same ? base:base+1)
    }
    private func reattach(_ key:String) {
        guard let item=sections.first(where:{$0.key==key}),let paragraph,let value=anchored(item,at:paragraph) else {return}
        replace(value,command:"reattach")
        reattaching=nil
    }
    private func insert(_ item:SectionBlock,command:String="insert",end:Bool=false) {
        guard sections.count<500 else {desk.message="This note already has 500 sections.";return}
        var next=sections
        let i=next.firstIndex(where:{$0.key==active}).map{$0+1} ?? next.count
        next.insert(item,at:end ? next.count:i)
        apply(next,command)
        select(item.key,Selection())
        jump=item.key
        if item.kind=="text" {focus=item.key} else {resign()}
    }
    private func split() {
        guard let paragraph,let i=sections.firstIndex(of:paragraph),
              let next=sections.splitSection(paragraph.key,at:selection.range(in:paragraph.bodyText).location) else {return}
        apply(next,"split")
        select(next[i+1].key,Selection())
        focus=next[i+1].key
        jump=focus
    }
    private func join(_ item:SectionBlock) {
        let list=desk.book.visibleSections
        guard let index=list.firstIndex(of:item),index>0,let next=sections.joinedSection(item.key,visible:list) else {
            desk.message="These paragraphs cannot be joined. Shorten them or reduce their formatting."
            return
        }
        let left=list[index-1]
        apply(next,"merge")
        select(left.key,Selection(start:left.bodyText.utf16.count))
        focus=left.key
        jump=focus
    }
    private func move(_ value:SectionBlock,_ delta:Int) {
        var updated=sections
        let shown=desk.book.visibleSections
        guard let i=shown.firstIndex(of:value),shown.indices.contains(i+delta),
              let from=updated.firstIndex(of:value),let to=updated.firstIndex(of:shown[i+delta]) else {return}
        updated.swapAt(from,to)
        apply(updated,"move")
        active=value.key
        jump=active
    }
    private func source(_ revision:Int) {
        Task {
            let call=Call(action:"revision",owner:desk.account?.owner,note:note,revision:revision)
            if let prior=await desk.projectCall(call)?.versionNote,desk.book.selected==note {
                desk.history=[prior]
                desk.panel = .history
            }
        }
    }
}
