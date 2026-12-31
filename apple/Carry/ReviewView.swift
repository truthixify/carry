import SwiftUI

struct ReviewView:View {
    @Bindable var desk:Desk
    let item:Review
    @State private var title=""
    @State private var combined=""
    @State private var merging=false
    @State private var keepOriginals=true
    private var canKeep:Bool {desk.canKeepOriginals(item)}
    @State private var original:Note?
    @State private var blocks:[SectionBlock]?
    @State private var base:Int?
    private var note:Note? {desk.book.note(item.write.note)}
    private var latest:String? {note?.textBlock(item.write.block)?.text}
    private var structured:Bool {item.write.blocks != nil}
    private var changed:Bool {base != nil && base != (note?.revision ?? 0)}
    private var applicable:Bool {structured ? note != nil && item.reason != "removed":latest != nil}
    var body:some View {
        if let note {
            let claims=(desk.account?.library?.claims ?? []).filter{$0.decision != nil && $0.concerns(item,in:note)}
            if !claims.isEmpty {
                Section("Citation review") {
                    Text("The source also needs attention. Compare the evidence before choosing between these edits.")
                    ForEach(claims){claim in
                        Button {
                            desk.decisionFilter="Review";desk.decisionID=claim.decision;desk.panel = .decisions
                        } label:{
                            VStack(alignment:.leading,spacing:3) {
                                Text(claim.fileName ?? "Review this source")
                                if let before=claim.before,let after=claim.after {
                                    Text(before.label+" → "+after.label)
                                } else {Text(claim.reason)}
                            }
                        }
                    }
                }
            }
            if item.write.base>0 {
                Section("Before the edits · Revision "+String(item.write.base)) {
                    if let original {
                        Text(original.title.noteTitle).font(.headline)
                        if structured {ReadSections(sections:original.blocks)}
                        else if let paragraph=original.textBlock(item.write.block) {Text(paragraph.text).textSelection(.enabled)}
                    } else {
                        Button("Show shared starting point") {
                            Task {
                                let call=Call(action:"revision",owner:desk.account?.owner,note:note.id,revision:item.write.base)
                                if let prior=await desk.projectCall(call)?.versionNote,prior.id==note.id,prior.space==note.space,
                                   prior.revision==item.write.base,desk.review?.id==item.id {original=prior}
                            }
                        }.disabled(desk.busy)
                    }
                }
            }
        }
        Section("In the workspace") {
            if let note {
                Text(note.title.noteTitle).font(.headline)
                Text(note.updatedBy+" · Revision "+String(note.revision)).font(.footnote).foregroundStyle(.secondary)
                if structured {ReadSections(sections:note.blocks)}
                else if let latest {Text(latest).textSelection(.enabled)}
                else {Text("The original text was removed.")}
                ForEach(note.pages ?? []) { page in
                    if page.removed {Text("Removed page")}
                    PagePreview(page:page,sections:note.blocks,photos:desk.photos).task {await desk.preparePhotos(in:note.space,sections:note.blocks)}
                }
            } else {Text("The original note was removed.")}
        }.onAppear {if base==nil {base=note?.revision ?? 0}}
        Section("Proposed by \(item.member ?? item.author)") {
            Text(item.write.title.noteTitle).font(.headline)
            if let proposed=item.write.blocks {ReadSections(sections:proposed)}
            else {Text(item.write.text).textSelection(.enabled)}
            ForEach(item.write.pages ?? []) {page in
                if page.removed {Text("Proposed removal")}
                PagePreview(page:page,sections:item.write.blocks ?? [],photos:desk.photos).task {await desk.preparePhotos(in:item.write.space,sections:item.write.blocks ?? [])}
            }
        }
        if changed {Section {Text("The note changed. Reopen Review to compare the new version.")}}
        if merging {
            Section("Combined version") {
                TextField("Note title",text:$title)
                if let blocks {
                    Text("This version includes independent edits from your workspace.").font(.footnote).foregroundStyle(.secondary)
                    ForEach(blocks,id:\.key) {section in
                        if section.kind=="text" {
                            TextField("Combined paragraph",text:Binding(get:{section.bodyText},set:{text in
                                guard let prior=self.blocks else {return}
                                self.blocks=trackQuestions(prior,prior.map{$0.key==section.key ? $0.replacing(text):$0})
                            }),axis:.vertical)
                        } else {ReadSections(sections:[section])}
                    }
                } else {TextEditor(text:$combined).frame(minHeight:120)}
                if canKeep {
                    Toggle("Keep both wordings in History",isOn:$keepOriginals)
                        .accessibilityIdentifier("review.keepOriginals")
                    Text("Only you can open the original proposal. Shared history shows the accepted revisions.")
                        .font(.footnote).foregroundStyle(.secondary)
                }
                Button("Save combined version") {finish("combine")}.disabled(changed || desk.busy)
            }
        }
        Section {
            if applicable {
                if !merging && item.write.pages?.isEmpty != false {
                    Button("Combine edits") {Task {await combine()}}
                }
                Button("Use proposed version") {finish("mine")}
            }
            Button("Keep proposal as a new note") {finish("copy")}
            Button("Dismiss proposed changes",role:.destructive) {finish("theirs")}
        }.disabled(changed || desk.busy || base==nil)
    }

    private func combine() async {
        guard let base,!changed else {return}
        if structured {
            let call=Call(action:"comparison",owner:desk.account?.owner,review:item.id,base:base)
            guard let result=await desk.projectCall(call)?.comparison,result.revision==base else {return}
            title=result.title
            blocks=result.blocks
        } else if let latest {
            title=note?.title ?? ""
            combined=latest+"\n\n"+item.write.text
        } else {return}
        merging=true
    }
    private func finish(_ choice:String) {
        guard let base,!changed,desk.review?.id==item.id else {return}
        let call=Call(action:"resolve",owner:desk.account?.owner,operation:newID(),title:choice=="combine" ? title:nil,
                      review:item.id,choice:choice,copy:choice=="copy" ? newID():nil,
                      text:choice=="combine" && !structured ? combined:nil,base:base,document:structured ? true:nil,
                      blocks:choice=="combine" ? blocks:nil,
                      keepOriginals:choice=="combine" && canKeep && keepOriginals ? true:nil)
        Task {await desk.perform(call)}
    }
}
