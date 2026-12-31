import SwiftUI

extension Desk {
    func toggleInspector() {
        guard !locked,stored,!writing,!editingDocument,book.selected != nil,book.studyScope != nil else {return}
        if !wideDesk {panel = .inspector;return}
        var pane=book.studyPane
        pane.inspectorOpen.toggle()
        setStudy(pane)
    }
}

// Derive the contents from the current draft. The saved layout has no text,
// file names or account identifiers from the inspector.
struct InspectedNote {
    let note,scope:String
    let citations:[SectionBlock]
    let attachments:[SectionBlock]
    let reviews:[Review]

    init?(_ book:Notebook,now:Date=Date()) {
        guard let note=book.selected,let scope=book.studyScope,!book.needsRecovery,
              book.local != nil || book.current != nil,
              book.local.map({$0.write.owner==book.owner}) != false else {return nil}
        if let account=book.account {
            guard (account.offlineUntil ?? 0)>now.alertMS,
                  account.spaces.contains(where:{$0.id==scope}),
                  account.library?.closed.contains(where:{$0.note==note || ($0.space==scope && $0.note==nil)}) != true,
                  book.current.map({$0.space==scope}) != false,
                  book.local.map({$0.write.space==scope}) != false else {return nil}
        }
        self.note=note
        self.scope=scope
        let sections=book.visibleSections
        citations=sections.filter {section in
            section["pdfCitation"] != nil || book.study?.citations[section.key]?.note==note ||
                InkRegion(block:section) != nil
        }
        attachments=sections.filter{$0.sourceReference != nil}
        reviews=book.account?.reviews.filter{$0.write.owner==book.owner && $0.write.note==note && $0.write.space==scope} ?? []
    }
}

struct NoteInspector:View {
    @Bindable var desk:Desk
    var body:some View {
        NavigationStack {
            List {
                InspectorSections(desk:desk,beside:true)
            }
            .listStyle(.insetGrouped)
            .scrollContentBackground(.hidden).background(Color.shelf)
            .navigationTitle("Note inspector").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement:.topBarLeading) {
                    Menu {
                        Button("Swap sides",systemImage:"arrow.left.arrow.right"){
                            var pane=desk.book.studyPane
                            pane.leading.toggle()
                            desk.setStudy(pane)
                        }.keyboardShortcut(WorkspaceKey.swap.binding)
                        Button("Reference",systemImage:"book.pages"){desk.showSource()}
                    } label:{Label("Panel options",systemImage:"ellipsis.circle")}
                }
                ToolbarItem(placement:.topBarTrailing) {
                    Button("Close inspector",systemImage:"xmark"){desk.toggleInspector()}
                        .accessibilityIdentifier("inspector.close")
                }
            }
        }
        .id(desk.book.selected)
    }
}

struct InspectorSections:View {
    @Bindable var desk:Desk
    let beside:Bool
    @State private var expired=false
    private var deadline:Int64? {
        [desk.session?.expiresAt,desk.account?.offlineUntil].compactMap{$0}.min()
    }
    private var available:InspectedNote? {
        guard !desk.locked,!expired,desk.session?.expired != true,
              desk.session?.owner==desk.account?.owner else {return nil}
        return InspectedNote(desk.book)
    }

    var body:some View {
        Group {
            if let item=available {
                if !item.reviews.isEmpty {
                    Section("Review") {
                        ForEach(item.reviews) {review in
                            Button {
                                guard available?.reviews.contains(where:{$0.id==review.id})==true else {return}
                                desk.reviewsID=review.id
                                desk.panel = .review
                            } label:{
                                Label("Proposed by \(review.member ?? review.author)",systemImage:"arrow.triangle.branch")
                            }
                        }
                    }
                }
                Section("Citations") {
                    if item.citations.isEmpty {
                        Text("Link a passage in a PDF or insert a line of handwriting to see its source here.")
                            .font(.callout).foregroundStyle(.secondary)
                    }
                    ForEach(item.citations,id:\.key) {paragraph in
                        citation(paragraph,in:item)
                    }
                    if beside,let source=desk.book.studyPane.source {
                        Button {desk.showSource(source)} label:{
                            Label {Text(verbatim:source.name).lineLimit(2)} icon:{Image(systemName:"pin")}
                        }.accessibilityHint("Return to the pinned PDF.")
                    }
                }
                if let space=desk.space,space.id==item.scope {
                    Section("Files & media") {
                        ForEach(item.attachments,id:\.key) {section in
                            if let ref=section.sourceReference,desk.account?.library?.files?.contains(where:{
                                $0.space==space.id && $0.file==ref.file && ($0.revision != ref.revision || $0.digest==ref.digest)
                            })==true {
                                NavigationLink {
                                    SourceReader(desk:desk,space:space,file:ref.file,initial:ref.revision,digest:ref.digest)
                                } label:{
                                    Label {Text(verbatim:ref.name).lineLimit(2)} icon:{Image(systemName:"paperclip")}
                                }
                            } else {Label("File unavailable",systemImage:"exclamationmark.triangle")}
                        }
                        Button("Files & sources",systemImage:"folder"){desk.panel = .sources}
                    }
                }
                Section("Tools") {
                    Button("Files, camera & voice",systemImage:"camera"){desk.panel = .intake}
                    if desk.book.current != nil,desk.book.local==nil {
                        Button("Switchbook",systemImage:"tablecells"){
                            guard available?.note==item.note,desk.book.local==nil else {return}
                            desk.openTools(space:item.scope,note:item.note)
                        }
                    }
                    Button("Review & alerts",systemImage:"tray"){
                        if desk.session==nil {desk.panel = .localReview} else {desk.inbox()}
                    }
                }
            } else {
                Text("Reopen this note to check access.")
            }
        }
        .task(id:deadline) {
            expired=false
            guard let deadline else {return}
            let delay=deadline.asDate.timeIntervalSinceNow
            if delay>0 {do {try await Task.sleep(for:.seconds(delay))}catch{return}}
            if !Task.isCancelled {expired=true}
        }
    }

    @ViewBuilder private func citation(_ block:SectionBlock,in item:InspectedNote)->some View {
        if let link=desk.book.pdfCitation(for:block.key) {
            Button {
                guard available?.note==item.note,desk.book.pdfCitation(for:block.key)==link else {return}
                desk.followQuote(block.key,besideDraft:beside)
            } label:{
                VStack(alignment:.leading,spacing:5) {
                    Text(verbatim:block.bodyText).lineLimit(3)
                    Label("\(link.source.name) · Page \(link.page+1)",systemImage:"doc.richtext")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }.accessibilityIdentifier("inspector.citation")
                .accessibilityHint("Open cited page").disabled(!desk.stored)
        } else if let region=InkRegion(block:block) {
            if desk.canReadHandwriting,desk.book.visiblePages.contains(where:region.matches) {
                Button {
                    guard available?.note==item.note else {return}
                    desk.panel=nil
                    desk.showOriginalWriting(region,from:item.note)
                } label:{
                    Label {Text(verbatim:block.bodyText).lineLimit(3)} icon:{Image(systemName:"pencil.tip")}
                }.accessibilityHint("Show original writing").disabled(!desk.stored)
            } else {Text("Original writing changed or removed")}
        } else {
            Label("Cited PDF unavailable",systemImage:"exclamationmark.triangle")
        }
    }
}
