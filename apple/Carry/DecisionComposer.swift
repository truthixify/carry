import SwiftUI

struct DecisionComposer:View {
    @Bindable var desk:Desk
    let source:Note
    let previous:Decision?
    let close:()->Void
    @State private var kind:String
    @State private var summary:String
    @State private var text:String
    @State private var target:String
    @State private var paragraph:String
    @State private var task:String
    @State private var due:String?
    @State private var recipients:String
    @State private var destination:String
    // The full proposal is pinned to the versions visible when editing began.
    private let notes:[Note]
    private let tasks:[ProjectTask]

    init(desk:Desk,source:Note,previous:Decision?,close:@escaping ()->Void) {
        self.desk=desk;self.source=source;self.previous=previous;self.close=close
        let available=desk.account?.notes.filter{$0.space==source.space} ?? []
        let openTasks=desk.account?.spaces.first(where:{$0.id==source.space})?.details.tasks.filter{!$0.done} ?? []
        notes=available;tasks=openTasks
        let e=previous?.effect ?? [:]
        let wanted=previous?.target["note"]?.string ?? source.id
        let first=available.first(where:{$0.id==wanted})?.blocks.first(where:{$0.kind=="text"})
        _kind=State(initialValue:previous?.effect.kind ?? "edit")
        _summary=State(initialValue:previous?.summary ?? "")
        _target=State(initialValue:wanted)
        _paragraph=State(initialValue:e["block"]?.string ?? first?.key ?? "")
        _text=State(initialValue:e["detail"]?.string ?? e["message"]?.string ?? e["text"]?.string ?? first?.bodyText ?? "")
        _task=State(initialValue:e["task"]?.string ?? openTasks.first?.id ?? "")
        _due=State(initialValue:e["due"]?.string)
        _destination=State(initialValue:e["destination"]?.string ?? "")
        _recipients=State(initialValue:e["recipients"]?.array.compactMap(\.string).joined(separator:", ") ?? "")
    }

    private var answer:Value? {previous?.proposal["answer"]}
    private var titleOnly:Bool {previous?.effect["field"] == .string("title")}
    private var note:Note? {notes.first{$0.id==target}}
    private var paragraphs:[SectionBlock] {note?.blocks.filter{$0.kind=="text"} ?? []}
    private var selected:SectionBlock? {paragraphs.first{$0.key==paragraph}}
    private func ref(_ n:Note)->Value {.object(["note":.string(n.id),"revision":.int(n.revision)])}
    private var proposal:Value? {
        guard !summary.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty,summary.utf16.count<=240 else {return nil}
        var e:SectionBlock=["kind":.string(kind)]
        switch kind {
        case "date":
            guard let target=tasks.first(where:{$0.id==task}),let due,target.due != due else {return nil}
            e["task"] = .string(task);e["previous"] = target.due.map(Value.string) ?? .null;e["due"] = .string(due)
        case "edit":
            guard let note,let selected else {return nil}
            if titleOnly {
                guard !text.isEmpty,text==text.trimmingCharacters(in:.whitespacesAndNewlines),text.utf16.count<=200,text != note.title else {return nil}
                e["field"] = .string("title")
            } else if text==selected.bodyText || text.utf16.count>100000 {return nil}
            e["block"] = .string(paragraph);e["target"] = ref(note);e["text"] = .string(text)
        case "warning":
            guard let note,!text.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty,text.utf16.count<=2000 else {return nil}
            e["target"] = ref(note);e["detail"] = .string(text)
        case "outside":
            guard let original=previous?.effect,!destination.isEmpty,text.utf16.count<=2000 else {return nil}
            e=original
            e["destination"] = .string(destination)
            e["recipients"] = .strings(recipients.split(separator:",").map{$0.trimmingCharacters(in:.whitespaces)}.filter{!$0.isEmpty})
            if e["recipients"] != original["recipients"] || e["destination"] != original["destination"] {e["grant"]=nil}
            e["message"] = .string(text)
        default:return nil
        }
        var proposed:SectionBlock=["summary":.string(summary),"source":ref(source),"effect":.object(e)]
        proposed["answer"]=answer
        return .object(proposed)
    }
    var body:some View {
        Section("Based on "+source.title.noteTitle+" · Revision "+String(source.revision)) {
            if previous==nil {
                Picker("What needs review?",selection:$kind) {
                    Text("A paragraph change").tag("edit")
                    Text("An evidence warning").tag("warning")
                    if !tasks.isEmpty {Text("A promised date").tag("date")}
                }.onChange(of:kind) {text=kind=="edit" ? selected?.bodyText ?? "":""}
            }
            TextField("Summary",text:$summary,axis:.vertical)
            if let original=answer?.object["response"]?.string {LabeledContent("Original answer",value:original)}
        }
        if kind=="date" {
            Section {
                Picker("Task",selection:$task) {ForEach(tasks){Text($0.title).tag($0.id)}}
                DueField(value:$due)
            }
        } else {
            if kind=="outside" {
                Section("A different destination or recipient requires a new connection and approval.") {
                    TextField("Destination",text:$destination)
                    TextField("Recipients, separated by commas",text:$recipients)
                }
            } else {
                Section {
                    if answer != nil {
                        Text(source.title.noteTitle+" · Revision "+String(source.revision))
                        if !titleOnly {Text(selected?.bodyText ?? "Original passage unavailable").foregroundStyle(.secondary)}
                    } else {
                    Picker("Target note",selection:$target) {
                        ForEach(notes){Text($0.title.noteTitle+" · Revision "+String($0.revision)).tag($0.id)}
                    }.onChange(of:target) {
                        paragraph=paragraphs.first?.key ?? ""
                        if kind=="edit" {text=paragraphs.first?.bodyText ?? ""}
                    }
                    if kind=="edit" {
                        Picker("Paragraph",selection:$paragraph) {
                            ForEach(Array(paragraphs.enumerated()),id:\.element.key) {i,p in
                                Text(String(i+1)+". "+String(p.bodyText.prefix(45))).tag(p.key)
                            }
                        }.onChange(of:paragraph) {text=selected?.bodyText ?? ""}
                        Text(selected?.bodyText ?? "").foregroundStyle(.secondary)
                    }
                    }
                }
            }
            Section(titleOnly ? "Proposed title":kind=="edit" ? "Proposed text":kind=="warning" ? "What to check":"Message") {
                TextEditor(text:$text).frame(minHeight:100).accessibilityLabel("Proposed content")
            }
        }
        Section {
            Button(previous==nil ? "Prepare for review":"Replace proposal") {
                guard let proposal else {return}
                var command:SectionBlock=["kind":.string(previous==nil ? "prepare":"amend"),"proposal":proposal]
                if let previous {
                    command["decision"] = .string(previous.id);command["version"] = .int(previous.version)
                }
                Task {if await desk.decide(source.space,command) {close()}}
            }.disabled(proposal==nil || desk.busy || !desk.stored)
            Button("Cancel",role:.cancel,action:close).disabled(desk.busy)
        }
    }
}
