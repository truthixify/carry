import SwiftUI

struct ShortWorkLink:View {
    @Bindable var desk:Desk
    var body:some View {
        Button {desk.panel = .spare} label:{
            HStack(spacing:12) {
                Image(systemName:"hourglass").font(.title3).frame(width:40)
                VStack(alignment:.leading,spacing:3) {
                    Text("Spare Five").font(.headline)
                    Text(desk.book.spare.active==nil ? "Choose work for the minutes you have.":"Pick up your short session.")
                        .font(.callout).foregroundStyle(.secondary)
                }
                Spacer()
                Image(systemName:"chevron.right").foregroundStyle(.secondary)
            }.padding(.vertical,10)
        }.buttonStyle(.plain)
    }
}

struct ShortWorkView:View {
    @Bindable var desk:Desk
    @State private var plan=ShortRequest()
    @State private var another=false
    @State private var preparing=false
    @Environment(\.scenePhase) private var phase
    private var journal:ShortJournal {desk.book.spare}
    // Each prompt starts at the top of its own form. Reusing a scrolled
    // form left the next question above the visible answer area.
    private var currentPrompt:String? {
        guard let active=journal.active,let index=active.current else {return nil}
        return active.id+"."+active.turns[index].id
    }
    private var options:ShortRequest {
        var value=plan
        if desk.offline {value.offline=true}
        return value
    }
    private func pause() {
        guard journal.active?.since != nil else {return}
        desk.changeBook{$0.spare.runs[0].pause()}
    }
    var body:some View {
        Form {
            if let account=desk.account {
                if !desk.message.isEmpty || !desk.stored {Notice(desk:desk)}
                if let active=journal.active,let i=active.current {
                    ShortWorkTurn(desk:desk,run:active,index:i)
                } else if !another,let recent=journal.runs.first {
                    Section {
                        Label("That’s the end of this list.",systemImage:"checkmark.circle")
                            .font(.headline)
                        Text("\(recent.turns.count) items · \(FocusRecord.duration(Int64(recent.spent)*1000)) spent")
                        Button("Choose another session"){another=true}
                    }
                } else {
                    setup(account)
                }
                if journal.active==nil {
                    ForEach(journal.pending){item in
                        Section("Answer saved here") {
                            if item.device != account.device {
                                Text("The earlier sign-in left an unsent answer. Check it before resuming delivery.")
                                if let attempt=journal.runs.first(where:{$0.id==item.session})?.turns.first(where:{$0.id==item.item}),
                                   attempt.item.visible(in:desk.book) {
                                    ShortResult(desk:desk,session:item.session,turn:attempt)
                                    Button(item.clip==nil ? "Resume answer delivery":"Resume answer and original recording delivery"){desk.retryAnswer(item.id)}
                                        .disabled(desk.busy)
                                }
                            } else {
                                Text(item.problem ?? "Waiting for the workspace to confirm this answer.")
                                Button("Retry delivery"){desk.retryAnswer(item.id)}.disabled(desk.busy)
                            }
                        }
                    }
                    ForEach(journal.runs){run in
                        Section(run.created.formatted(date:.abbreviated,time:.shortened)){
                            ForEach(run.turns.filter{$0.item.visible(in:desk.book)}){turn in
                                ShortResult(desk:desk,session:run.id,turn:turn)
                            }
                        }
                    }
                }
            } else {
                Section {
                    Text("Sign in to prepare source-linked work and send answers to Review.")
                    Button("Sign in"){desk.signIn()}
                }
            }
        }
        .id(currentPrompt)
        .scrollDismissesKeyboard(.interactively)
        .toolbar {
            ToolbarItemGroup(placement:.keyboard) {
                Spacer()
                Button("Done"){UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder),to:nil,from:nil,for:nil)}
            }
        }
        .onAppear {
            if plan.selected.isEmpty,let selected=desk.space?.id ?? journal.items.first(where:{$0.visible(in:desk.book)})?.space ?? desk.account?.spaces.first?.id {
                plan.selected.insert(selected)
            }
        }
        .onChange(of:phase){if phase == .background {pause()}}
        .onDisappear{pause()}
        .sheet(isPresented:$preparing){PrepareShortWork(desk:desk,project:(desk.space?.id).flatMap({plan.selected.contains($0) ? $0:nil}) ?? plan.selected.sorted().first){space in
            plan.selected.insert(space)
        }}
    }
    @ViewBuilder private func setup(_ account:Account)->some View {
        let list=ShortPlan(options,book:desk.book)
        Section {
            Stepper("\(plan.minutes) minutes",value:$plan.minutes,in:1...60)
            Picker("Input",selection:$plan.input) {
                ForEach(ShortInput.allCases,id:\.self){v in Text(desk.book.region.label(v.label)).tag(v)}
            }
            Toggle("Three flashcards",isOn:$plan.cards)
            Toggle("Use downloaded material only",isOn:$plan.offline).disabled(desk.offline)
            DisclosureGroup("Projects · \(plan.selected.count)") {
                ForEach(account.spaces){space in
                    Toggle(space.title,isOn:Binding(get:{plan.selected.contains(space.id)},set:{on in
                        if on {plan.selected.insert(space.id)} else {plan.selected.remove(space.id)}
                    }))
                }
            }
        } header:{Text("Time on this "+desk.label)}
          footer:{if desk.offline {Text("Offline. Only material on this device is available.")}}
        Section {
            if list.selected.isEmpty {
                Text(journal.items.isEmpty ? "Prepare a question from a saved paragraph, a title choice or a practice card.":"Nothing fits yet. Try more minutes, another project or a different input.")
                ForEach(list.reasons.keys.sorted(),id:\.self){reason in Text(desk.book.region.label(reason)).font(.footnote)}
            } else {
                if !list.reasons.isEmpty {
                    DisclosureGroup("Why other items didn’t fit") {
                        ForEach(list.reasons.keys.sorted(),id:\.self){reason in
                            LabeledContent(desk.book.region.label(reason),value:String(list.reasons[reason] ?? 0))
                        }
                    }
                }
                ForEach(list.selected){item in
                    VStack(alignment:.leading,spacing:4){
                        Text(item.prompt).font(.headline)
                        Text(item.title.noteTitle+" · "+Duration.seconds(item.seconds).formatted(.units(allowed:[.minutes,.seconds],width:.abbreviated))).font(.callout)
                        Text(desk.book.region.label(item.reason)).font(.footnote).foregroundStyle(.secondary)
                    }
                }
                Button {
                    if desk.changeBook({try $0.planShortWork(options,expected:list.selected)}) {another=false}
                } label:{Text("Start \(list.selected.count) \(list.selected.count==1 ? "item":"items")").frame(maxWidth:.infinity)}
                    .buttonStyle(.borderedProminent).accessibilityIdentifier("spare.start")
            }
            Button("Prepare a short task",systemImage:"plus"){preparing=true}
        } header:{Text(plan.cards ? "\(list.selected.count) of 3 cards ready":"\(list.selected.count) fit · \(list.reserved/60) min")}
        if !journal.items.isEmpty {
            Section("Prepared on this device") {
                ForEach(journal.items.filter{$0.visible(in:desk.book)}){v in
                    DisclosureGroup(v.prompt) {
                        Text(v.title.noteTitle+" · "+desk.book.region.label(v.format.label))
                        if let reason=v.problem(in:desk.book,offline:options.offline) {Text(desk.book.region.label(reason))}
                        Button("Open original paragraph"){desk.openSection(note:v.note,revision:v.revision,block:v.block)}
                        Button("Remove from prepared list",role:.destructive){desk.changeBook{$0.spare.items.removeAll{$0.id==v.id}}}
                    }
                }
            }
        }
    }
}

struct ShortResult:View {
    @Bindable var desk:Desk
    let session:String
    let turn:ShortTurn
    var body:some View {
        let decision=desk.decisions.first{$0.id==turn.decision && $0.space==turn.item.space}
        DisclosureGroup {
            Text(turn.item.title.noteTitle)
            if !turn.response.isEmpty {Text(turn.response).textSelection(.enabled)}
            if let url=desk.shortInbox.shortRecording(turn.recording) {ListenToClip(url:url)}
            if !turn.rewrite.isEmpty {LabeledContent("Proposed",value:turn.rewrite)}
            if let saved=desk.book.savedShortDraft(session:session,item:turn.id) {
                if let reason=turn.item.problem(in:desk.book,offline:desk.offline) {Text(desk.book.region.label(reason))}
                Button("Resume this answer") {
                    desk.changeBook{try $0.resumeShortDraft(saved)}
                }.disabled(desk.locked || !desk.stored || desk.session?.expired==true)
                Text("Start a new session with just this item. Your previous attempt stays in history.")
                    .font(.footnote).foregroundStyle(.secondary)
            }
            if let decision {
                Button("Open "+decision.status){desk.inbox(decision.id)}
            }
            if turn.result == .missed || turn.result == .recalled,let answer=turn.item.expected {
                LabeledContent("Expected",value:answer)
                if let check=turn.checkedAnswer {
                    Text(desk.book.region.label(check.label))
                    LabeledContent("Checked here",value:check.checked.formatted())
                }
            }
        } label:{
            VStack(alignment:.leading){
                Text(turn.item.prompt).lineLimit(2)
                Text((decision?.status ?? desk.book.region.label(turn.result.label))+" · \(turn.seconds) sec").font(.footnote)
            }
        }
    }
}

struct PrepareShortWork:View {
    @Bindable var desk:Desk
    let project:String?
    let saved:(String)->Void
    @Environment(\.dismiss) private var dismiss
    @State private var source:Note?
    @State private var block=""
    @State private var kind:ShortFormat = .explanation
    @State private var prompt=""
    @State private var first=""
    @State private var second=""
    @State private var expected=""
    @State private var rule:ExerciseRule?
    @State private var evidence=""
    @State private var minutes=3
    private var notes:[Note] {
        (desk.account?.notes ?? []).filter{n in
            desk.book.draft(n.id)==nil && n.blocks.contains{$0.kind=="text" && !$0.bodyText.isEmpty} &&
                desk.account?.spaces.contains(where:{$0.id==n.space})==true
        }
    }
    private var preferred:Note? {
        notes.first{$0.id==desk.book.selected && $0.space==project} ?? notes.first{$0.space==project} ?? notes.first
    }
    var body:some View {
        NavigationStack {
            Form {
                if let account=desk.account,let note=source ?? preferred,
                   let current=notes.first(where:{$0.id==note.id && $0.space==note.space}) {
                    let passages=note.blocks.filter{$0.kind=="text" && !$0.bodyText.isEmpty}
                    let passage=passages.first(where:{$0.key==block}) ?? passages[0]
                    let evidenceItems=(account.library?.claims ?? []).filter{$0.space==note.space && $0.note==note.id && $0.block==passage.key && $0.current==$0.cited && $0.before != nil && ["valid","kept"].contains($0.state)}
                    let claim=evidenceItems.first(where:{$0.id==evidence}) ?? evidenceItems.first
                    Section("Source and destination") {
                        Picker("Note",selection:Binding(get:{note.id},set:{key in source=notes.first{$0.id==key};block="";evidence=""})){
                            ForEach(notes){item in
                                Text((account.spaces.first(where:{$0.id==item.space})?.title ?? "")+" · "+item.title.noteTitle).tag(item.id)
                            }
                        }
                        Picker("Paragraph",selection:Binding(get:{passage.key},set:{block=$0;evidence=""})){
                            ForEach(passages,id:\.key){para in Text(String(para.bodyText.prefix(55))).tag(para.key)}
                        }
                        Text(passage.bodyText).font(.system(.body,design:.serif)).lineLimit(7)
                        if current.revision != note.revision {
                            Text("This note changed while you were preparing the task. Check the new wording before saving.")
                            Button("Review updated note"){source=current;block="";evidence=""}
                        }
                    }
                    Section {
                        Picker("Task",selection:$kind){
                            ForEach(ShortFormat.allCases,id:\.self){v in Text(desk.book.region.label(v.label)).tag(v)}
                        }.onChange(of:kind){minutes=kind == .card ? 1:kind == .headline ? 2:3}
                        TextField("Question",text:$prompt,axis:.vertical).accessibilityIdentifier("spare.question")
                        if kind == .headline {
                            TextField("First title",text:$first)
                            TextField("Second title",text:$second)
                        } else if kind.practice {
                            TextField("Expected answer",text:$expected,axis:.vertical)
                            Picker("Answer check",selection:$rule) {
                                Text("Compare it myself").tag(nil as ExerciseRule?)
                                ForEach(ExerciseRule.allCases,id:\.self){rule in
                                    Text(desk.book.region.label(rule.label)).tag(Optional(rule))
                                }
                            }
                            if rule != nil {
                                Text("Checked on this device. Spaces at the start and end are ignored.").font(.footnote).foregroundStyle(.secondary)
                            }
                        } else if kind == .citation {
                            if let claim {
                                Picker("Citation",selection:Binding(get:{claim.id},set:{evidence=$0})){
                                    ForEach(evidenceItems){item in Text(item.before?.label ?? "").tag(item.id)}
                                }
                            } else {Text("Choose a paragraph with a verified citation.")}
                        }
                        Stepper("\(minutes) min",value:$minutes,in:1...60)
                    }
                    let value=ShortItem(account:account,note:note,block:passage.key,format:kind,prompt:prompt,seconds:minutes*60,
                        choices:kind == .headline ? [first,second]:[],expected:kind.practice ? expected:nil,rule:kind.practice ? rule:nil,claim:kind == .citation ? claim:nil)
                    Button("Keep on this device"){
                        guard let value else {return}
                        if desk.changeBook({book in
                            guard value.visible(in:book),book.draft(value.note)==nil,
                                  book.note(value.note)?.revision==value.revision else {throw CarryIssue.unconfirmed}
                            book.spare.items.append(value)
                        }) {saved(note.space);dismiss()}
                    }.disabled(value==nil || !desk.stored || desk.locked || desk.session?.expired==true)
                } else {
                    ContentUnavailableView("Save a paragraph first",systemImage:"text.alignleft",description:Text("Choose a workspace note with saved text. Local edits stay separate."))
                }
            }
            .onAppear{if source==nil {source=preferred}}
            .scrollDismissesKeyboard(.interactively)
            .navigationTitle("Prepare a task").navigationBarTitleDisplayMode(.inline)
            .toolbar{
                ToolbarItem(placement:.cancellationAction){Button("Cancel"){dismiss()}}
                ToolbarItemGroup(placement:.keyboard) {
                    Spacer()
                    Button("Done"){UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder),to:nil,from:nil,for:nil)}
                }
            }
        }
    }
}

struct ShortAnswerDetail:View {
    @Bindable var desk:Desk
    let item:Decision
    let answer:SectionBlock
    var body:some View {
        Section("Original answer") {
            if let prompt=answer["prompt"]?.string {Text(prompt).font(.headline)}
            if let response=answer["response"]?.string,!response.isEmpty {Text(response).textSelection(.enabled)}
            if let clip=answer["clip"]?.string {
                if let info=desk.account?.library?.captures?.first(where:{$0.id==clip && $0.space==item.space && $0.kind=="audio"}),
                   let id=info.note,desk.book.note(id)?.space==item.space {
                    Button("Open original recording",systemImage:"waveform"){desk.select(id);desk.panel=nil}
                } else {Text("Original recording unavailable.")}
            }
            if let thread=answer["thread"]?.object["id"]?.string,
               let note=desk.book.note(item.source["note"]?.string),note.space==item.space {
                Button("Open original question") {
                    desk.select(note.id)
                    desk.focusedDiscussion=thread
                    desk.panel = .feedback
                }
            }
            if let source=AnswerCitation.spot(answer["support"]) {
                if let file=AnswerCitation.file(source,space:item.space,in:desk.book) {
                    Label(file.name+" · v"+file.revision,systemImage:"quote.opening").font(.footnote)
                    NavigationLink("Open answer citation") {
                        PassageScreen(desk:desk,space:item.space,source:source)
                    }.disabled(desk.offline)
                } else {Text("The cited version changed or is unavailable.")}
            }
            if let citation=answer["evidence"]?.object["claim"]?.string,
               let claim=desk.account?.library?.claims?.first(where:{$0.id==citation && $0.space==item.space}) {
                Text(claim.before?.label ?? claim.reason)
                if let comparison=claim.decision {Button("Compare citation"){desk.inbox(comparison)}}
            }
            if item.state=="changed",let latest=desk.book.note(item.target["note"]?.string),latest.space==item.space {
                let live=item.effect["field"] == .string("title") ? latest.title:latest.textBlock(answer["block"]?.string)?.text
                LabeledContent("Current version",value:live ?? "Passage unavailable")
            }
        }
    }
}
