import SwiftUI

struct PracticeQuestion:View {
    @Bindable var desk:Desk
    let card:PracticeCard
    let round:PracticeRound
    @State private var begin=Date()
    @State private var removing:PracticeDraft?
    private var saved:PracticeDraft? {desk.book.practiceDraft(card)}
    private var current:PracticeDraft {
        if let saved,saved.current(card,owner:desk.book.owner) {return saved}
        return PracticeDraft(card,owner:desk.book.owner)
    }
    private var answer:String {current.answer}
    private var loop:LoopPlan {current.loop}
    private func update<T>(_ key:WritableKeyPath<PracticeDraft,T>)->Binding<T> {
        Binding(get:{current[keyPath:key]},set:{value in
            var next=current
            next[keyPath:key]=value
            if next.answer.utf16.count>2000 {
                desk.message=String(localized:"Keep your practice answer within 2,000 characters.")
                return
            }
            desk.changeBook{try $0.savePracticeDraft(next)}
        })
    }
    var body:some View {
        Section {
            Text(round.prompt).font(.headline)
            if let saved,!saved.current(card,owner:desk.book.owner) {
                Label("Earlier draft · check the updated question",systemImage:"exclamationmark.triangle")
                PracticeResponse(choice:saved.fields)
                if saved.program==(round.check=="loop") {
                    Button("Use my draft for this question"){
                        let next=PracticeDraft(card,owner:desk.book.owner,answer:saved.answer,loop:saved.loop)
                        guard desk.book.practiceDraft(card)==saved else {return}
                        desk.changeBook{try $0.savePracticeDraft(next,replace:saved)}
                    }
                }
            } else if round.check=="loop" {program}
            else {
                TextField("Your answer",text:update(\.answer),axis:.vertical)
                Button("Check answer"){
                    check(["kind":.string("text"),"text":.string(answer)])
                }.disabled(answer.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty || answer.utf16.count>2000)
            }
            if let saved {
                Label("Unfinished answer on this device",systemImage:"internaldrive").font(.footnote)
                Button("Discard unfinished answer",role:.destructive){removing=saved}
            }
        } header:{Text("Round \(round.number) · "+(round.origin=="edited" ? "Your question":card.format))}
        footer:{Text("Each attempt is saved on this device first. Your next example and review date arrive after sync.")}
        .confirmationDialog("Discard this unfinished answer?",isPresented:Binding(get:{removing != nil},set:{if !$0 {removing=nil}}),
                            titleVisibility:.visible,presenting:removing){expected in
            Button("Discard unfinished answer",role:.destructive){desk.changeBook{try $0.clearPracticeDraft(expected)}}
        }
    }
    private var program:some View {
        Group {
            if let tests=round.tests {
                DisclosureGroup("See the four test cases") {
                    ForEach(tests,id:\.self){input in
                        Text(verbatim:"\(input) → \(input.reduce(0,+))").font(.system(.callout,design:.monospaced))
                    }
                }
            }
            Picker("First index",selection:update(\.loop.start)){Text("0").tag(0);Text("1").tag(1)}
            Picker("Continue while",selection:update(\.loop.limit)){
                Text("index < count − 1").tag(-1)
                Text("index < count").tag(0)
                Text("index < count + 1").tag(1)
            }
            Picker("Update",selection:update(\.loop.step)) {
                Text("Add the current value").tag("add")
                Text("Subtract it").tag("subtract")
                Text("Count one").tag("count")
            }
            Text(loop.description).font(.system(.callout,design:.monospaced)).textSelection(.enabled)
            Button("Check four cases",systemImage:"play.circle") {
                check(["kind":.string("loop"),"program":.object(loop.fields)])
            }
        }
    }
    private func check(_ choice:SectionBlock) {
        desk.checkPractice(card,choice:choice,seconds:Int(Date().timeIntervalSince(begin)))
    }
}
private extension LoopPlan {
    var description:String {
        let delta=limit==0 ? "":limit>0 ? " + 1":" − 1"
        let update=step=="count" ? "+= 1":step=="subtract" ? "−= a[i]":"+= a[i]"
        return "sum = 0\ni = \(start)\nwhile i < count\(delta) {\n  sum \(update)\n  i += 1\n}\nreturn sum"
    }
}
struct PracticeResponse:View {
    let choice:SectionBlock
    var body:some View {
        if let text=choice["text"]?.string {Text(text).textSelection(.enabled)}
        if let p=choice["program"]?.object,let start=p["start"]?.integer,let limit=p["limit"]?.integer,let step=p["step"]?.string {
            Text(LoopPlan(start:start,limit:limit,step:step).description).font(.system(.callout,design:.monospaced))
        }
    }
}
struct LoopProof:View {
    let tests:[LoopCheck]
    var body:some View {
        VStack(alignment:.leading,spacing:8) {
            Text("\(tests.filter(\.passed).count) of \(tests.count) passed").font(.headline)
            ForEach(Array(tests.enumerated()),id:\.offset){_,t in
                Label {
                    VStack(alignment:.leading) {
                        Text(String(describing:t.input)).font(.system(.callout,design:.monospaced))
                        Text("Expected \(t.expected) · "+(t.actual.map{"got \($0)"} ?? t.problem ?? "failed"))
                            .font(.subheadline)
                    }
                } icon:{
                    Image(systemName:t.passed ? "checkmark.circle":"xmark.circle")
                        .accessibilityLabel(t.passed ? "Passed":"Failed")
                }
            }
        }
    }
}
