import SwiftUI

struct HistoryView:View {
    @Bindable var desk:Desk
    @State private var pending:Call?
    @State private var compare:Int?
    private var current:Note? {desk.book.current}
    private var canRevise:Bool {desk.book.local==nil && !desk.busy && desk.stored && !desk.offline}
    var body:some View {
        if let current,desk.history.first?.id==current.id {
            if desk.book.local != nil {
                Section {Text("Compare a revision to bring one paragraph into your draft. Save the draft before restoring a whole version.").font(.callout)}
            }
            ForEach(desk.history,id:\.revision) { note in
                Section("Revision \(note.revision) · \(note.updatedBy)") {
                    Text(note.updatedAt.asDate,style:.date).font(.caption)
                    if let from=note.fromRevision {
                        Text((note.commands?.first=="undo" ? "Undid edit in":"Restored from")+" revision \(from)").font(.caption)
                    }
                    edition(note)
                    if note.hasOriginals==true && current.space==note.space {
                        NavigationLink {
                            OriginalWordings(desk:desk,revision:note)
                        } label:{
                            Label("Original wordings",systemImage:"arrow.triangle.merge")
                        }.accessibilityIdentifier("history.originals.\(note.revision)")
                        .accessibilityHint("Read the saved and proposed paragraphs before they were combined.")
                    }
                    if note.revision != current.revision {
                        Button(LocalizedStringKey(compare==note.revision ? "Hide comparison":"Compare with current")) {
                            compare=compare==note.revision ? nil:note.revision
                        }.accessibilityIdentifier("Compare revision \(note.revision)")
                        if compare==note.revision {
                            Text("Current revision \(current.revision)").font(.subheadline.weight(.semibold)).foregroundStyle(.secondary)
                            paragraphs(in:note)
                            edition(current)
                        }
                        Button("Restore revision \(note.revision)") {request(note,current,"restore")}.disabled(!canRevise)
                    }
                    if note.revision>1 && note.device==desk.account?.device {
                        Button("Undo my revision \(note.revision)") {request(note,current,"undo")}.disabled(!canRevise)
                    }
                }
            }
            if let oldest=desk.history.last,oldest.revision>1 {
                Button("Earlier revisions") {
                    Task { await desk.perform(Call(action:"history",note:current.id,before:oldest.revision)) }
                }.disabled(desk.busy)
            }
            Section { Text("Restoring or undoing adds a revision. Earlier versions stay available.").font(.footnote) }
                .confirmationDialog(pending?.command=="undo" ? "Undo this edit?":"Restore this version?",
                    isPresented:Binding(get:{pending != nil},set:{if !$0 {pending=nil}}),titleVisibility:.visible,presenting:pending) { call in
                    Button("Save as a new revision") {Task {await desk.perform(call)}}.disabled(!canRevise)
                    Button("Cancel",role:.cancel) {}
                } message:{ call in
                    Text(call.command=="undo" ? "Carry checks whether another device changed the same content.":"The whole note, including its paper and annotations, returns to revision \(call.revision ?? 0). The current version stays in History.")
                }
        } else {Text("This note is no longer available here.")}
    }
    @ViewBuilder private func paragraphs(in earlier:Note)->some View {
        let changes=ParagraphChange.between(earlier,and:desk.book)
        if !changes.isEmpty {
            Text("Changed paragraphs").font(.headline)
            ForEach(changes) {change in
                NavigationLink {ReviewParagraph(desk:desk,change:change)} label:{
                    HStack(spacing:10) {
                        VStack(alignment:.leading,spacing:4) {
                            Text("Section \(change.number)").font(.caption).foregroundStyle(.secondary)
                            if change.working.bodyText.isEmpty {Text("Empty paragraph").italic()}
                            else {Text(verbatim:change.working.bodyText).lineLimit(2)}
                        }
                        Spacer()
                    }.frame(minHeight:44).contentShape(Rectangle())
                }.accessibilityIdentifier("history.paragraph.\(change.number)")
                    .accessibilityHint("Review wording from this revision and your draft.")
                    .disabled(!desk.stored || desk.busy)
            }
        }
    }
    @ViewBuilder private func edition(_ item:Note) -> some View {
        Text(item.title.noteTitle).font(.headline)
        ReadSections(sections:item.blocks.onVisiblePages(item.pages ?? []))
        ForEach(item.pages?.filter{!$0.removed} ?? []) {page in PagePreview(page:page,sections:item.blocks,photos:desk.photos).task {await desk.preparePhotos(in:item.space,sections:item.blocks.onVisiblePages(item.pages ?? []))}}
    }
    private func request(_ earlier:Note,_ latest:Note,_ command:String) {
        guard earlier.id==latest.id,canRevise else {return}
        pending=Call(action:"revise",owner:desk.account?.owner,operation:newID(),note:latest.id,
                     base:latest.revision,command:command,revision:earlier.revision)
    }
}
