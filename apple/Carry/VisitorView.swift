import SwiftUI

struct VisitorView:View {
    @Bindable var screen:OfficeScreen
    let page:VisitorPage
    @State private var draft:VisitorDraft
    @State private var removing:OfficeQuestion?
    @State private var flag:OfficeQuestion?
    private var desk:Desk {screen.desk}
    init(screen:OfficeScreen,page:VisitorPage) {
        self.screen=screen;self.page=page
        let clean=VisitorDraft(owner:screen.owner,code:page.code,edition:page.board.edition ?? 0)
        let prior=screen.desk.book.office.questions.first{$0.id==clean.id && $0.owner==clean.owner && $0.edition==clean.edition}
        _draft=State(initialValue:prior ?? clean)
    }
    var body:some View {
        TimelineView(.periodic(from:.now,by:1)) {_ in
            if screen.fresh && screen.serverNow<page.board.expires.asDate {
                VStack(alignment:.leading,spacing:18) {
                    OfficePreview(board:page.board){draft.question=$0}
                    Divider()
                    form
                    let own=page.own.filter{$0.expires.asDate>screen.serverNow}
                    if !own.isEmpty {
                        Text("Your questions").font(.headline)
                        ForEach(own){q in history(q)}
                    }
                }.padding(.vertical,6).disabled(screen.working)
            } else {
                Text("Check access again to view published material.")
                Button("Check again"){Task {await screen.load()}}
            }
        }
        .onChange(of:draft.question){_,_ in keep()}
        .onChange(of:draft.personal){_,_ in keep()}
        .onChange(of:draft.days){_,_ in keep()}
        .confirmationDialog("Delete this question and any reply for you and the owner?",
            isPresented:Binding(get:{removing != nil},set:{if !$0 {removing=nil}}),presenting:removing){q in
            Button("Delete question",role:.destructive){Task {await screen.run(page.change(q,kind:"forget"))}}
        }
        .confirmationDialog("Flag this conversation for the owner to review?",
            isPresented:Binding(get:{flag != nil},set:{if !$0 {flag=nil}}),presenting:flag){q in
            Button("Report to owner"){Task {await screen.run(page.change(q,kind:"flag"))}}
        }
    }
    private var form:some View {
        Group {
            TextField("Ask a question",text:$draft.question,axis:.vertical).lineLimit(2...8)
            Toggle("Ask the owner personally",isOn:$draft.personal)
            OfficeRetention(days:$draft.days)
            Text("The owner sees your words under a visitor label. Avoid contact details. Other visitors can’t see your question. Keep it for up to \(min(page.board.days,draft.days)) days or until this publication ends, whichever comes first.").font(.footnote).foregroundStyle(.secondary)
            if draft.question.utf16.count>1600 {Text("Shorten your question to 1,600 characters.")}
            Button("Submit question",systemImage:"paperplane"){submit()}
                .buttonStyle(.borderedProminent)
                .disabled(draft.question.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty || draft.question.utf16.count>1600 || !desk.stored)
        }
    }
    private func keep() {
        draft.operation=newID()
        desk.changeBook{try $0.keepQuestion(draft)}
    }
    private func submit() {
        let chosen=draft
        guard let command=try? chosen.submit(page.code),desk.changeBook({try $0.keepQuestion(chosen)}) else {return}
        Task {
            guard await screen.run(command) else {return}
            if desk.changeBook({$0.office.questions.removeAll{$0.operation==chosen.operation}}),draft.operation==chosen.operation {
                draft=VisitorDraft(owner:screen.owner,code:page.code,edition:chosen.edition)
            }
        }
    }
    private func history(_ q:OfficeQuestion)->some View {
        VStack(alignment:.leading,spacing:8) {
            Divider()
            Text(q.question).font(.headline)
            if let reply=q.reply {
                Text(q.state=="cited" ? "Published answer":"Reply from the owner").font(.subheadline).foregroundStyle(.secondary)
                Text(reply)
                if let source=q.source {Label(source,systemImage:"book").font(.callout)}
            } else {Text(q.state=="declined" ? "The owner declined this request.":"Waiting for the owner")}
            Text("Removed by "+q.expires.asDate.formatted()).font(.footnote)
            if q.flag==true {Text("Reported to the owner")}
            HStack {
                if q.flag != true {Button("Report"){flag=q}}
                Spacer()
                Button("Delete",role:.destructive){removing=q}
            }.buttonStyle(.borderless)
        }
    }
}
