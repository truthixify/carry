import SwiftUI

struct PracticeComposer:View {
    @Bindable var desk:Desk
    var changing:PracticeCard?
    @Environment(\.dismiss) private var dismiss
    @State private var noteID=""
    @State private var revision=0
    @State private var passage=""
    @State private var selection=""
    @State private var style="card"
    @State private var level="standard"
    @State private var marker:LectureMarker?
    @State private var exam:ExamRef?
    private var notes:[Note] {
        (desk.account?.notes ?? []).filter {n in
            desk.book.draft(n.id)==nil && (changing==nil || changing?.note==n.id) &&
                (desk.practiceSpace==nil || desk.practiceSpace==n.space) && desk.account?.spaces.contains(where:{$0.id==n.space})==true
        }
    }
    private var selected:Note? {notes.first{$0.id==noteID}}
    var body:some View {
        NavigationStack {
            Form {
                if !desk.message.isEmpty {Notice(desk:desk)}
                if notes.isEmpty {Text("First save a note to this project. Open changes must sync before making a question.")}
                else {
                    Picker("Saved note",selection:$noteID) {
                        ForEach(notes){note in Text(note.title.noteTitle).tag(note.id)}
                    }.disabled(changing != nil)
                    if let n=selected {
                        if n.revision==revision {
                            material(n)
                            if changing==nil {
                                Section {
                                    Picker("Format",selection:$style) {
                                        Text("Flashcard").tag("card")
                                        Text("Quick check").tag("check")
                                        Text("Worked exercise").tag("exercise")
                                        Text("Second Try").tag("loop")
                                    }
                                    PracticeLevel(level:$level)
                                    PracticeExam(desk:desk,space:n.space,exam:$exam)
                                } footer:{
                                    if style=="loop" {Text("Choose a passage about a loop or array. Check a fixed sum exercise with four input arrays. Your project remains unchanged.")}
                                    else if style=="exercise" {Text("Use a worked rule such as a mean, percentage or slope. Check the generated example before studying.")}
                                }
                            }
                            confirmation(n)
                        } else {
                            Text("This note changed. Review the current passage before using it.")
                            Button("Review latest note"){select(n)}
                        }
                    } else {Text("Choose a current saved note.")}
                }
            }
            .navigationTitle(changing==nil ? "Make practice":"Check new source").navigationBarTitleDisplayMode(.inline)
            .toolbar{ToolbarItem(placement:.cancellationAction){Button("Cancel"){dismiss()}}}
            .onAppear {
                guard revision==0 else {return}
                if let n=notes.first(where:{$0.id==desk.book.current?.id}) ?? notes.first {select(n)}
            }
            .onChange(of:noteID){_,_ in if let selected {select(selected)}}
        }
    }
    private func select(_ n:Note) {
        noteID=n.id;revision=n.revision
        selection="";marker=nil;exam=nil
        passage=n.blocks.first(where:{$0.kind=="text" && !$0.bodyText.isEmpty})?.key ?? ""
    }
    @ViewBuilder private func material(_ n:Note)->some View {
        let markers=desk.book.markers.filter{$0.note==n.id && $0.lesson != nil && $0.current(in:desk.book)}
        let paragraphs=n.blocks.filter{$0.kind=="text" && !$0.bodyText.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty}
        Section("Source · revision \(revision)") {
            if !markers.isEmpty || marker != nil {
                Picker("Material",selection:Binding(get:{marker?.id},set:{id in marker=markers.first{$0.id==id}})) {
                    Text("Note passage").tag(nil as String?)
                    ForEach(markers){m in Text(m.value.timestamp+" · "+m.value.title).tag(Optional(m.id))}
                }
            }
            if let m=marker {
                if desk.book.marker(m.id)==m,let lesson=m.lesson {
                    Text(lesson.source.text).textSelection(.enabled)
                    if m.practiceSource["mistake"] != nil {Text("Uses your missed check for this explanation.").font(.footnote)}
                } else {Text("This explanation changed. Select the current material again.")}
            } else if paragraphs.isEmpty {Text("Add some text or choose an explained marker.")}
            else {
                Picker("Paragraph",selection:$passage) {
                    ForEach(paragraphs,id:\.key){b in Text(String(b.bodyText.prefix(66))).tag(b.key)}
                }.onChange(of:passage){_,_ in selection=""}
                TextField("Optional exact words from the paragraph",text:$selection,axis:.vertical)
                if let value=picked(n),let quote=value.selected(n) {Text(quote).textSelection(.enabled)}
                else {Text("Use an exact phrase from this paragraph.")}
                Text("Your selection includes at most 4,000 characters.").font(.footnote).foregroundStyle(.secondary)
            }
        }
    }
    private func picked(_ n:Note)->LectureValue? {
        guard let t=n.textBlock(passage)?.text else {return nil}
        var value=LectureValue(revision:n.revision)
        do {try value.select(passage,text:t,selection:selection);return value} catch {return nil}
    }
    private func source(_ n:Note)->SectionBlock? {
        if let m=marker {
            guard desk.book.marker(m.id)==m,m.current(in:desk.book),m.note==n.id else {return nil}
            return m.practiceSource
        }
        guard let p=picked(n)?.passage else {return nil}
        return ["kind":.string("passage"),"revision":.int(revision),"block":.string(p.block),"start":.int(p.start),"end":.int(p.end)]
    }
    @ViewBuilder private func confirmation(_ n:Note)->some View {
        let selected=source(n)
        let repeated=desk.book.practiceCards.first{card in
            marker != nil && card.marker==marker?.id && card.source["edition"]?.integer==marker?.edition &&
                card.style==(changing?.style ?? style) && card.id != changing?.id
        }
        Section {
            if let repeated {
                Button("Open existing practice"){desk.showPractice(card:repeated.id);dismiss()}
            } else {
                Button(changing==nil ? "Use this material":"Replace source and check again") {
                    guard let selected else {return}
                    if let changing {
                        if desk.postPractice(changing,"refresh",["source":.object(selected)]) {dismiss()}
                    } else if desk.makePractice(n,source:selected,style:style,difficulty:level,exam:exam) {dismiss()}
                }.disabled(selected==nil || desk.busy)
            }
        } footer:{
            Text(changing==nil ? "Carry will generate a question from this selection when connected.":"Earlier attempts stay in your history. Start fresh with a question from this selection.")
        }
    }
}
struct PracticeLevel:View {
    @Binding var level:String
    var body:some View {
        Picker("Difficulty",selection:$level) {
            Text("Short").tag("short")
            Text("Standard").tag("standard")
            Text("Stretch").tag("stretch")
        }
    }
}
struct PracticeExam:View {
    @Bindable var desk:Desk
    let space:String
    @Binding var exam:ExamRef?
    var body:some View {
        let events=desk.book.exams(for:space)
        Picker("Exam",selection:Binding(get:{exam?.id},set:{id in exam=events.first{$0.id==id}?.examRef})) {
            Text("No exam").tag(nil as String?)
            ForEach(events){e in Text(e.value.title+" · "+e.when.formatted()).tag(Optional(e.id))}
        }
        if let exam,!events.contains(where:{$0.examRef==exam}) {Text("The exam changed. Check the new date or choose no exam.")}
    }
}
