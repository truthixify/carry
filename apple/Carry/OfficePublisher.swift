import SwiftUI

struct OfficePublisher:View {
    @Bindable var screen:OfficeScreen
    @State var draft:OfficeDraft
    @State private var preview=false
    @State private var confirm=false
    @State private var remove:OfficeFact?
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var phase
    private var desk:Desk {screen.desk}
    private var allowed:Bool {
        guard screen.valid,desk.stored,draft.owner==screen.owner,draft.value.valid,
              desk.account?.spaces.contains(where:{$0.id==draft.space})==true else {return false}
        let interval=draft.value.expires.asDate.timeIntervalSinceNow
        return interval>60 && interval<=90*86400
    }
    var body:some View {
        NavigationStack {
            Form {
                if !desk.message.isEmpty || !desk.stored {Notice(desk:desk)}
                if preview {
                    OfficePreview(board:draft.value)
                    Section {
                        Button(draft.version==0 ? "Publish office hours":"Publish replacement"){confirm=true}
                            .disabled(!allowed || screen.working)
                    } header:{Text("Owner controls")} footer:{
                        Text(draft.version==0 ? "Anyone signed in to Carry with the link can read this material and ask questions.":"Publishing gives you a new link and permanently removes questions and replies from this version. Block and mute settings remain.")
                    }
                } else {
                    Section {
                        Picker("Private project",selection:$draft.space) {
                            ForEach(desk.account?.spaces ?? []){s in Text(s.title).tag(s.id)}
                        }.disabled(draft.version != 0)
                        TextField("Public title",text:$draft.value.title,axis:.vertical)
                        DatePicker("Expires",selection:Binding(get:{draft.value.expires.asDate},set:{draft.value.expires=$0.alertMS}),
                                   in:Date()...Date().addingTimeInterval(90*86400))
                        Picker("Answer policy",selection:$draft.value.policy) {
                            Text("Match published questions").tag("published")
                            Text("Review every question").tag("owner")
                        }
                        OfficeRetention(days:$draft.value.days)
                    } header:{Text("On this device")} footer:{
                        Text("Your project name stays private. Enter a separate public title and choose an expiry within 90 days. Use only material you have permission to publish.")
                    }
                    ForEach($draft.value.facts){$fact in
                        OfficeFactEditor(fact:$fact,canDelete:draft.value.facts.count>1){remove=fact}
                    }
                    Section {
                        if draft.value.facts.count<20 {Button("Add another fact",systemImage:"plus"){draft.value.facts.append(OfficeFact())}}
                        Button("Preview as a visitor",systemImage:"eye"){preview=true}.disabled(!allowed)
                    } footer:{
                        if !allowed {Text("Give this page a title and a future expiry. Each fact needs a question, published answer and source.")}
                    }
                }
            }
            .disabled(screen.working)
            .navigationTitle(preview ? "Visitor preview":"Office hours draft").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement:.cancellationAction) {
                    Button(preview ? "Edit":"Close") {
                        if preview {preview=false}
                        else if desk.changeBook({try $0.keepOffice(draft)}) {dismiss()}
                    }.disabled(screen.working)
                }
            }
            .onChange(of:draft.value){_,_ in save()}
            .onChange(of:draft.space){_,_ in save()}
            .interactiveDismissDisabled(screen.working || !desk.stored)
            .confirmationDialog("Remove this fact from the draft?",isPresented:Binding(get:{remove != nil},set:{if !$0 {remove=nil}}),presenting:remove){f in
                Button("Remove fact",role:.destructive){draft.value.facts.removeAll{$0.id==f.id}}
            }
            .confirmationDialog(draft.version==0 ? "Publish the visitor preview?":"Replace the link and delete previous questions and replies?",
                isPresented:$confirm,titleVisibility:.visible){
                if draft.version==0 {Button("Publish"){publish()}}
                else {Button("Replace publication",role:.destructive){publish()}}
            }
            .overlay {if phase != .active {PrivacyCover()}}
        }
    }
    private func save() {
        draft.operation=newID()
        desk.changeBook{try $0.keepOffice(draft)}
    }
    private func publish() {
        guard allowed,desk.changeBook({try $0.keepOffice(draft)}) else {return}
        let chosen=draft
        Task {
            guard await screen.run(chosen.command) else {return}
            desk.changeBook{$0.office.publications.removeAll{$0.operation==chosen.operation}}
            screen.selected=nil;dismiss()
        }
    }
}
private struct OfficeFactEditor:View {
    @Binding var fact:OfficeFact
    let canDelete:Bool
    let remove:()->Void
    var body:some View {
        Section {
            TextField("Exact question",text:$fact.question,axis:.vertical)
            ForEach(fact.aliases.indices,id:\.self){i in
                TextField("Another wording",text:Binding(get:{fact.aliases.indices.contains(i) ? fact.aliases[i]:""},
                    set:{v in if fact.aliases.indices.contains(i){fact.aliases[i]=v}}),axis:.vertical)
            }
            if fact.aliases.count<5 {Button("Add another wording"){fact.aliases.append("")}}
            if !fact.aliases.isEmpty {Button("Remove last wording"){_ = fact.aliases.popLast()}}
            TextField("Published answer",text:$fact.statement,axis:.vertical).lineLimit(2...10)
            TextField("Source and location",text:$fact.source,axis:.vertical)
            if !fact.valid {Text("Use up to 240 characters for each question and source, and 1,200 for the answer.").font(.footnote)}
            if canDelete {Button("Remove fact",role:.destructive,action:remove)}
        } header:{Text("Published fact")}
    }
}
struct OfficeRetention:View {
    @Binding var days:Int
    var body:some View {
        Picker("Keep questions for",selection:$days) {
            Text("1 day").tag(1);Text("7 days").tag(7);Text("30 days").tag(30)
        }
    }
}
struct OfficePreview:View {
    let board:OfficeBoard
    var ask:((String)->Void)?
    var body:some View {
        VStack(alignment:.leading,spacing:14) {
            Text(board.title).font(.title2.weight(.medium))
            Text("Available until "+board.expires.asDate.formatted()).font(.footnote).foregroundStyle(.secondary)
            Text(board.policy=="owner" ? "The owner reviews every question.":"A matching question can receive a published answer. Personal requests and exceptions go to the owner.")
            Text("Questions and replies stay for up to \(board.days) days or until this publication ends, whichever comes first.").font(.footnote)
            ForEach(board.facts){f in
                Divider()
                Text(f.question).font(.headline)
                Text(f.statement).textSelection(.enabled)
                Label(f.source,systemImage:"book").font(.callout).foregroundStyle(.secondary)
                if !f.aliases.isEmpty {DisclosureGroup("Also answers"){ForEach(f.aliases.indices,id:\.self){i in Text(f.aliases[i])}}}
                Button("Ask this question"){ask?(f.question)}.buttonStyle(.borderless).disabled(ask==nil)
            }
        }.padding(.vertical,6)
    }
}
