import SwiftUI

struct PracticeDetail:View {
    @Bindable var desk:Desk
    let card:PracticeCard
    @State private var delete=false
    @State private var refresh=false
    @State private var editing:PracticeCard?
    @State private var exam:ExamRef?
    @State private var changingExam=false
    private var active:Bool {card.eligible(in:desk.book)}
    private var pending:LessonPost? {desk.book.waitingLesson(card.id)}
    var body:some View {
        Section {
            Text(card.name).font(.title3.weight(.medium))
            if let problem=card.problem {Text(problem)}
            else if !active && card.state=="active" {Text("Review your latest note or exam and sync to continue.")}
            Text(card.title+" · revision \(card.revision)").font(.callout).foregroundStyle(.secondary)
        } header:{Text(card.format+" · "+card.difficulty+" · \(card.minutes) min")}
        if let latest=card.attempts.last,card.state != "changed",latest.edition==card.edition {recent(latest)}
        if active,let r=card.round {
            if !card.needsJudgment,pending==nil {
                PracticeQuestion(desk:desk,card:card,round:r).id("\(card.id)-\(r.edition)-\(r.number)")
            }
            proof(r)
        } else if let id=card.marker,desk.book.marker(id) != nil {
            Button("Review lecture marker"){desk.showLecture(marker:id)}
        }
        review.disabled(pending != nil)
        if !card.attempts.isEmpty || !card.history.isEmpty {history}
        KeptWork(desk:desk,action:"practice",target:card.id)
        Section {
            Button("Delete practice",role:.destructive){delete=true}
                .confirmationDialog("Delete this question and all its practice history?",isPresented:$delete) {
                    Button("Delete practice",role:.destructive) {
                        if desk.postPractice(card,"forget"){desk.practiceSelection=nil}
                    }
                }
        }.disabled(pending != nil)
        .sheet(isPresented:$refresh){PracticeComposer(desk:desk,changing:card)}
        .sheet(item:$editing){snapshot in PracticeCorrection(desk:desk,card:snapshot)}
    }
    private func recent(_ a:PracticeAttempt)->some View {
        Section {
            if let prompt=a.prompt {Text(prompt).font(.callout)}
            PracticeResponse(choice:a.choice)
            Text(a.feedback)
            if let checks=a.checks {LoopProof(tests:checks)}
            if let answer=a.expected,a.outcome != "correct" {Text("Expected · "+answer)}
            if active,card.needsJudgment {
                Button("My answer is correct"){judge(a,"correct")}
                Button("I missed it"){judge(a,"missed")}
            }
        } header:{Text("Last attempt · "+a.outcome.capitalized)}
        footer:{Text(a.judged==nil ? "Saved in your workspace":"Your assessment · only fresh checked examples count toward mastery")}
        .disabled(pending != nil)
    }
    private func judge(_ a:PracticeAttempt,_ outcome:String) {
        desk.postPractice(card,"judge",["attempt":.string(a.id),"outcome":.string(outcome)])
    }
    private func proof(_ r:PracticeRound)->some View {
        DisclosureGroup("Review source and explanation") {
            Text(card.excerpt ?? "Check the current source.").textSelection(.enabled)
            if let id=card.marker {Button("Open Lost Here"){desk.showLecture(marker:id)}}
            else if let section=card.source["block"]?.string,let start=card.source["start"]?.integer,let end=card.source["end"]?.integer {
                Button("Go to this passage"){desk.openSection(note:card.note,revision:card.revision,block:section,start:start,end:end)}
            }
            Text(r.origin=="edited" ? "Your correction":"Study explanation").font(.headline)
            Text(r.explanation)
            if let example=r.example {Text("Example · "+example)}
            DisclosureGroup("Show expected answer"){Text(r.expected).textSelection(.enabled)}
            if r.check != "loop" {Button("Correct this question"){editing=card}.disabled(pending != nil)}
        }
    }
    @ViewBuilder private var review:some View {
        Section("Review schedule") {
            if active {
                Text(card.dueText+" · "+card.reason)
                Menu("Postpone") {
                    Button("30 minutes"){postpone(30)}
                    Button("2 hours"){postpone(120)}
                    Button("1 day"){postpone(1440)}
                }
                Button("Skip this review"){desk.postPractice(card,"skip")}
            }
            if let at=card.deadline {Text("Exam · "+at.asDate.formatted())}
            if changingExam {
                PracticeExam(desk:desk,space:card.space,exam:$exam)
                Button(exam==nil ? "Unlink exam":"Confirm exam") {
                    if desk.postPractice(card,"exam",exam.map{["exam":.object($0.fields)]} ?? [:]) {changingExam=false}
                }.disabled(exam != nil && !desk.book.exams(for:card.space).contains{$0.examRef==exam})
                Button("Cancel"){changingExam=false}
            } else {
                Button(card.exam==nil ? "Choose an exam":"Review exam date") {
                    exam=desk.book.exams(for:card.space).first{$0.id==card.exam?.id}?.examRef
                    changingExam=true
                }
            }
            Button("Review and replace material"){refresh=true}
            if card.state != "changed" {
                Button(card.state=="excluded" ? "Include in practice":"Exclude from practice") {
                    desk.postPractice(card,"exclude",["excluded":.bool(card.state != "excluded")])
                }
            }
        }
    }
    private func postpone(_ minutes:Int) {desk.postPractice(card,"postpone",["minutes":.int(minutes)])}
    private var history:some View {
        DisclosureGroup("History · \(card.attempts.count) attempts"){
            ForEach(card.attempts.reversed()){a in
                DisclosureGroup(a.at.asDate.formatted()+" · "+a.outcome.capitalized) {
                    Text("Question \(a.edition) · round \(a.round) · \(a.seconds)s").font(.footnote)
                    if let prompt=a.prompt {Text(prompt)}
                    PracticeResponse(choice:a.choice)
                    if let expected=a.expected {Text("Expected · "+expected)}
                    if let checks=a.checks {LoopProof(tests:checks)}
                    if a.judged != nil {Text("Self-assessed")}
                    if a.edition != card.edition {Text("Earlier version · excluded from current progress")}
                }
            }
            ForEach(Array(card.history.reversed().enumerated()),id:\.offset){_,h in
                VStack(alignment:.leading,spacing:4) {
                    Text(h.action)
                    if let prompt=h.prompt {Text(prompt)}
                    if let expected=h.expected {Text("Earlier key · "+expected)}
                    Text(h.at.asDate.formatted()+" · next "+h.next.asDate.formatted()).font(.footnote).foregroundStyle(.secondary)
                }
            }
        }
    }
}
private struct PracticeCorrection:View {
    @Bindable var desk:Desk
    let card:PracticeCard
    @Environment(\.dismiss) private var dismiss
    @State private var concept:String
    @State private var prompt:String
    @State private var expected:String
    @State private var difficulty:String
    init(desk:Desk,card:PracticeCard) {
        self.desk=desk;self.card=card
        _concept=State(initialValue:card.name)
        _prompt=State(initialValue:card.round?.prompt ?? "")
        _expected=State(initialValue:card.round?.expected ?? "")
        _difficulty=State(initialValue:card.difficulty)
    }
    var body:some View {
        NavigationStack {
            Form {
                if desk.book.card(card.id)==card,card.eligible(in:desk.book) {
                    Section("Compare the original") {Text(card.excerpt ?? "").textSelection(.enabled)}
                    Section {
                        TextField("Concept",text:$concept,axis:.vertical)
                        TextField("Question",text:$prompt,axis:.vertical)
                        TextField("Expected answer",text:$expected,axis:.vertical)
                        PracticeLevel(level:$difficulty)
                    } footer:{Text("Earlier attempts remain in history. Your correction starts a new question with fresh progress.")}
                    if !desk.message.isEmpty {Notice(desk:desk)}
                    Button("Save correction") {
                        if desk.postPractice(card,"edit",["concept":.string(concept),"prompt":.string(prompt),
                           "expected":.string(expected),"difficulty":.string(difficulty)]) {dismiss()}
                    }.disabled([concept,prompt,expected].contains{$0.utf16.count>1000 || $0.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty})
                } else {
                    Text("The question changed. Copy any edits before reopening.")
                    Text([concept,prompt,expected].joined(separator:"\n")).textSelection(.enabled)
                }
            }
            .navigationTitle("Correct question").navigationBarTitleDisplayMode(.inline)
            .toolbar{ToolbarItem(placement:.cancellationAction){Button("Cancel"){dismiss()}}}
        }
    }
}
