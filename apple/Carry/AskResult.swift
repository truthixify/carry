import SwiftUI

struct AskResult:View {
    @Bindable var desk:Desk
    let turn:AskTurn
    @State private var selected:Note?
    var body:some View {
        Section {
            Text(turn.request).font(.headline)
            Text(turn.input+" · "+turn.zone.identifier).font(.footnote).foregroundStyle(.secondary)
            Button("Correct request"){desk.conversation?.correct(turn)}
        } header:{Text("You asked")}
        if turn.scope.valid(desk.book,at:Date()),desk.conversation?.visible==turn.id {
            switch turn.intent {
            case .gap:gap
            case .date,.resume,.find:matches
            case .tomorrow:MovePreview(desk:desk,turn:turn)
            case .applications:ApplicationPreview(desk:desk,turn:turn)
            case .tool:
                Section("Choose a saved note"){
                    let notes=turn.scope.notes(desk.book,at:Date()).filter{desk.book.draft($0.id)==nil}
                    if notes.isEmpty {AskReply("Save a note here first.",in:desk.book.region)}
                    ForEach(notes){n in
                        Button(n.title.noteTitle+" · "+(desk.account?.spaces.first{$0.id==n.space}?.title ?? "")){
                            desk.openTools(space:n.space,note:n.id,request:turn.request,block:turn.scope.block)
                        }
                    }
                    Button("Dismiss",role:.cancel){desk.conversation?.visible=nil}
                }
            case .edit,.prepare:material
            case .unknown:
                Section {
                    AskReply("I can look up a dated note, find a passage, continue work, plan tomorrow, suggest a short activity, prepare a note or review applications. Try one request at a time.",in:desk.book.region)
                    AskReply("No action taken.",in:desk.book.region).font(.footnote).foregroundStyle(.secondary)
                }
            }
        }
    }
    @ViewBuilder private var gap:some View {
        let fit=GapOffer(desk.book,scope:turn.scope,zone:turn.zone,offline:desk.offline)
        Section("Available now") {
            if let time=fit.meeting {Text("Next appointment · "+time.agendaText(.dateTime.hour().minute(),in:turn.zone))}
            Text(verbatim:fit.reply(in:desk.book.region)).environment(\.layoutDirection,desk.book.region.replies.direction)
            if let choice=fit.choice {
                switch choice {
                case .short(let item):
                    Text(item.prompt).font(.headline)
                    Text(item.title+" · revision \(item.revision)")
                    Text(item.source).lineLimit(4)
                case .practice(let item):
                    Text(item.name).font(.headline)
                    Text(item.title+" · revision \(item.revision)")
                case .task(let t):
                    Text(t.value.title).font(.headline)
                    if let note=desk.book.note(t.value.note){Text(note.title.noteTitle)}
                }
                Button("Open this activity · \(choice.minutes) min"){desk.startInGap(turn,expected:fit)}
            }
            Button("Check calendar"){desk.panel = .calendar}
        }
    }
    @ViewBuilder private var matches:some View {
        let found=AskLookup(turn,book:desk.book)
        Section {
            if found.clarify {AskReply("Which original did you mean? These matches are still separate.",in:desk.book.region)}
            if found.more {AskReply("Showing 50 matches. Choose a project or use more specific words.",in:desk.book.region).font(.footnote)}
            if found.matches.isEmpty {
                AskReply("No matching passage or saved place in the selected material. Try another source or use Find followed by the exact words.",in:desk.book.region)
            }
            ForEach(found.matches){match in
                AskMatchView(desk:desk,turn:turn,match:match)
            }
        } header:{
            Text(found.day.map{"Matches for "+$0} ?? "Original material")
        } footer:{
            Text("Dated matches use saved versions, saved places and recent project activity. Newer drafts stay here until you choose what to save.")
        }
    }
    @ViewBuilder private var material:some View {
        let prepare=turn.intent == .prepare
        let options=turn.scope.notes(desk.book,at:Date()).filter{desk.book.draft($0.id)==nil}
        Section {
            if options.isEmpty {AskReply("Save a note in this project first. A draft is still on this device.",in:desk.book.region)}
            ForEach(options){n in
                Button(n.title.noteTitle+" · revision \(n.revision)"){selected=n}
            }
        } header:{Text(prepare ? "Choose a saved note for Last Bar":"Choose a note for an edit proposal")}
        footer:{AskReply(prepare ? "You’ll see the required files, download size and time before preparing.":"The next screen previews your proposed change. Applying it requires a separate decision.",in:desk.book.region)}
        .sheet(item:$selected){snapshot in
            if turn.scope.valid(desk.book,at:Date()),desk.book.note(snapshot.id)?.revision==snapshot.revision,
               desk.book.draft(snapshot.id)==nil,turn.scope.includes(snapshot) {
                if prepare {PackComposer(desk:desk,selected:snapshot.id)}
                else {
                    NavigationStack {
                        Form {DecisionComposer(desk:desk,source:snapshot,previous:nil){selected=nil}}
                            .navigationTitle("Propose an edit").navigationBarTitleDisplayMode(.inline)
                    }
                }
            } else {AskReply("The current material changed. Review it first.",in:desk.book.region).padding()}
        }
    }
}

private struct AskMatchView:View {
    @Bindable var desk:Desk
    let turn:AskTurn
    let match:AskMatch
    private var n:Note {match.note}
    private func highlight(_ phrase:Phrase)->AttributedString {
        var word=AttributedString(phrase.match)
        word.inlinePresentationIntent = .stronglyEmphasized
        return AttributedString(phrase.before)+word+AttributedString(phrase.after)
    }
    var body:some View {
        VStack(alignment:.leading,spacing:8) {
            Text(n.title.noteTitle).font(.headline)
            Text(match.space+" · v\(match.revision)").font(.subheadline)
            Text(match.date.agendaText(.dateTime.year().month().day().hour().minute(),in:turn.zone)+" · "+match.reply(in:desk.book.region))
                .font(.footnote).foregroundStyle(.secondary)
            if case .find=turn.intent,let phrase=match.surroundings {
                Text(highlight(phrase)).textSelection(.enabled)
                if let location=match.passage,desk.book.draft(n.id)==nil {
                    Text((location.start+1).formatted()+"–"+location.end.formatted()).font(.caption.monospacedDigit())
                    Button("Use this paragraph for follow-up questions"){desk.focusOn(match,from:turn)}
                        .buttonStyle(.borderless)
                }
            } else if let quote=match.excerpt {Text(quote).textSelection(.enabled)}
            if let place=match.place,place.state=="ready",place.position?.revision==n.revision {
                if let question=place.question {Label(question,systemImage:"questionmark.bubble")}
                if let task=place.position?.next {Text(task)}
                if let s=place.position?.source {Text("Source · version "+s.revision)}
                if !desk.offline {
                    NavigationLink("Review place, question and source") {
                        if turn.scope.valid(desk.book,at:Date()){ReturnScreen(desk:desk,place:place)}
                        else {Text("This context is no longer available.")}
                    }
                }
            }
            if desk.book.draft(n.id) != nil {
                Button("Review local draft"){desk.select(n.id);desk.panel=nil}
            } else if match.place?.position?.source != nil,match.revision==n.revision {
                if desk.offline {Text("Reconnect to verify this source before following the saved place.")}
                else {Text("Follow the saved place after reviewing its source.").font(.footnote)}
            } else if match.revision==n.revision {
                Button("Open original"){
                    guard turn.scope.valid(desk.book,at:Date()),n.revision==desk.book.note(n.id)?.revision,
                          desk.book.draft(n.id)==nil else {desk.message="Review the current note first.";return}
                    desk.openSection(note:n.id,revision:n.revision,block:match.block,start:match.start,end:match.end)
                    if desk.panel==nil {desk.recordOutcome(turn,"Opened a saved note.")}
                }
            } else if !desk.offline {
                Button("Compare in history") {
                    guard turn.scope.valid(desk.book,at:Date()) else {return}
                    desk.select(n.id)
                    Task {await desk.perform(Call(action:"history",owner:turn.scope.owner,note:n.id))}
                }
            } else {Text("Reconnect to open earlier versions.")}
        }.buttonStyle(.borderless)
    }
}

struct ApplicationPreview:View {
    @Bindable var desk:Desk
    let turn:AskTurn
    @State private var records:[ApplicationLine]
    @State private var shown=false
    init(desk:Desk,turn:AskTurn){
        self.desk=desk;self.turn=turn
        _records=State(initialValue:ApplicationLine.extract(desk.book,scope:turn.scope))
    }
    private var chosen:[ApplicationLine] {records.filter(\.included)}
    var body:some View {
        if records.isEmpty {
            Section {
                AskReply("No application entries in saved text, lists or tables here. Choose a different note or save your draft first.",in:desk.book.region)
            }
        } else if !records.allSatisfy({$0.current(desk.book)}) {
            AskReply("The source changed. Ask again to review the new mapping.",in:desk.book.region)
        } else if shown {
            Section("Proposed application tracker"){
                ScrollView(.horizontal){
                    Grid(alignment:.leading,horizontalSpacing:24,verticalSpacing:12){
                        GridRow {
                            Text("Organization");Text("Role");Text("Status");Text("Submitted")
                        }.font(.headline)
                        ForEach(chosen){line in
                            GridRow {
                                Text(line.organization);Text(line.role);Text(line.status);Text(line.date.isEmpty ? "Unknown":line.date)
                            }
                        }
                    }.textSelection(.enabled)
                }
                Group {
                    AskReply("Included rows · {count}",in:desk.book.region,count:chosen.count)
                    AskReply("Rows left out · {count}",in:desk.book.region,count:records.count-chosen.count)
                    AskReply("This preview is private. Unselected rows stay in the original notes. No tool has been created.",in:desk.book.region)
                }.font(.footnote)
                if let draft=try? ToolDraft.applications(chosen,in:desk.book,zone:turn.zone.identifier) {
                    NavigationLink("Build application tracker"){ToolBuilder(desk:desk,draft:draft)}
                } else {
                    AskReply("Select valid entries from one project and at most twelve notes at a time.",in:desk.book.region)
                }
                Button("Review the selection"){shown=false}
                Button("Cancel preview",role:.cancel){desk.conversation?.visible=nil}
            }
        } else {
            Section {
                AskReply("Which applications belong? Check the original wording. Uncertain entries start unchecked.",in:desk.book.region)
                ForEach($records){$line in
                    DisclosureGroup {
                        Text(line.title+" · revision \(line.revision)").font(.footnote)
                        Text(line.original).textSelection(.enabled)
                        if let reason=line.warning {Text(reason).font(.footnote).foregroundStyle(.secondary)}
                        Toggle("Include this row",isOn:$line.included)
                        TextField("Organization",text:$line.organization)
                        TextField("Role",text:$line.role)
                        TextField("Status",text:$line.status)
                        TextField("Submitted · YYYY-MM-DD",text:$line.date)
                        if !line.valid {Text("Check the name and any date. Leave unknown dates blank.")}
                        Button("Open source"){
                            if line.current(desk.book) {desk.openSection(note:line.note,revision:line.revision,block:line.block)}
                        }
                    } label:{
                        Label(line.organization.isEmpty ? line.title:line.organization,systemImage:line.included ? "checkmark.circle":"circle")
                    }
                }
                Button("Preview \(chosen.count) rows"){shown=true}.disabled(chosen.isEmpty || !chosen.allSatisfy(\.valid))
                Button("Cancel",role:.cancel){desk.conversation?.visible=nil}
            } header:{Text("Proposed rows")} footer:{Text("Review up to 100 entries at a time. This selection changes no notes and sends nothing outside Carry.")}
        }
    }
}
