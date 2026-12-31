import SwiftUI

struct FeedbackComposer:View {
    let desk:Desk
    let target:SharedTarget
    let anchor:SectionBlock
    let owner:Bool
    let saved,cancel:()->Void
    @State private var pasted=true
    @State private var label=""
    @State private var origin=""
    @State private var dated=false
    @State private var when=Date()
    @State private var text=""
    @State private var publish=false
    private var valid:Bool {
        let question=text.trimmingCharacters(in:.whitespacesAndNewlines)
        return !question.isEmpty && text.utf16.count<=6000 &&
          (!owner || !pasted || (!label.isEmpty && !origin.isEmpty && label.utf16.count<=100 && origin.utf16.count<=240))
    }
    var body:some View {
        Section("Attach a question") {
            Text(anchor["quote"]?.string ?? "").font(.system(.body,design:.serif))
            if owner {
                Picker("Source",selection:$pasted) {
                    Text("Pasted feedback").tag(true)
                    Text("My question").tag(false)
                }
                if pasted {
                    TextField("Attribution",text:$label)
                    TextField("Original source",text:$origin)
                    Toggle("Original date known",isOn:$dated)
                    if dated {DatePicker("Date",selection:$when,in:...Date())}
                    Text("This name is a label. It gives nobody access.").font(.footnote)
                }
            }
            TextField("Question",text:$text,axis:.vertical).accessibilityIdentifier("Discussion question")
            if owner {Toggle("Show to people with access to this note",isOn:$publish)}
            else {Text("The owner and other participants can see this discussion.").font(.footnote)}
            Button("Attach question") {Task {await submit()}}.disabled(!valid || desk.busy)
            Button("Cancel",action:cancel).disabled(desk.busy)
        }
    }
    private func submit() async {
        var c=target.command("question",["anchor":.object(anchor),"text":.string(text),"publish":.bool(!owner || publish)])
        if owner && pasted {
            var credit:SectionBlock=["label":.string(label),"origin":.string(origin)]
            if dated {credit["when"] = .int(Int(when.timeIntervalSince1970*1000))}
            c["imported"] = .object(credit)
        }
        if await desk.collaborate(c) {saved()}
    }
}

struct ThreadRow:View {
    let desk:Desk
    let target:SharedTarget
    let room:SharedRoom
    let thread:Discussion
    let move:()->Void
    let refresh:(String)->Void
    @State private var text=""
    @State private var editing:String?
    var body:some View {
        Section(thread.resolved ? "Resolved":"Open question") {
            Text(thread.anchor["quote"]?.string ?? "").font(.system(.body,design:.serif))
            if thread.anchor["detached"] == .bool(true) {
                Text("These words changed. The owner can select a new passage.").foregroundStyle(.secondary)
            }
            ForEach(thread.messages){m in
                message(m)
            }
            if room.role=="owner",target.access==nil,!thread.resolved,thread.anchor["detached"] != .bool(true),let message=thread.messages.last {
                Button("Answer with voice",systemImage:"waveform"){desk.prepareQuestion(thread,message,note:room.selected?.id,voice:true)}
                Button("Answer in Spare Five",systemImage:"hourglass"){desk.prepareQuestion(thread,message,note:room.selected?.id)}
            }
            if room.canSpeak {
                TextField(editing==nil ? "Reply":"Corrected message",text:$text,axis:.vertical)
                Button(editing==nil ? "Post reply":"Save correction") {Task {await post()}}
                    .disabled(text.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty || text.utf16.count>6000 || desk.busy)
                if editing != nil {Button("Cancel"){editing=nil;text=""}}
                if ["owner","editor"].contains(room.role) {
                    Button(thread.resolved ? "Reopen question":"Resolve question") {Task {await decide()}}.disabled(desk.busy)
                }
                if room.role=="owner" {Button("Reattach",action:move)}
            }
            DisclosureGroup("Thread history") {
                ForEach(thread.history.indices,id:\.self) {i in
                    let event=thread.history[i]
                    VStack(alignment:.leading) {
                        Text(event.label)
                        Text(event.by+" · "+event.at.asDate.formatted()).font(.caption)
                        if let quote=event.anchor?["quote"]?.string {Text(quote)}
                    }
                }
            }
        }
    }
    @ViewBuilder private func message(_ m:Discussion.Message)->some View {
        VStack(alignment:.leading,spacing:5) {
            if let credit=m.imported {
                Text(credit.label+" · Pasted feedback").font(.headline)
                Text(credit.origin+" · "+(credit.when?.asDate.formatted() ?? "Original date unknown")).font(.footnote)
            }
            Text((m.by==room.me ? "You · ":"")+m.by+" · "+m.at.asDate.formatted()).font(.caption).foregroundStyle(.secondary)
            Text(m.current).textSelection(.enabled)
            if let corrections=m.corrections,!corrections.isEmpty {
                DisclosureGroup("Earlier wording") {
                    Text(m.text)
                    ForEach(0..<(corrections.count-1),id:\.self){i in Text(corrections[i].text)}
                }
            }
        }
        if m.by==room.me && m.imported==nil && room.canSpeak {
            Button("Correct my message") {editing=m.id;text=m.current}
        }
    }
    private func post() async {
        var c=target.command(editing==nil ? "reply":"correct",["thread":.string(thread.id),"text":.string(text)])
        if let editing {
            c["version"] = .int(thread.version)
            c["message"] = .string(editing)
        }
        if await desk.collaborate(c) {
            refresh(editing==nil ? "Reply saved.":"Correction saved.")
            editing=nil;text=""
        }
    }
    private func decide() async {
        let c=target.command("status",["thread":.string(thread.id),"version":.int(thread.version),"resolved":.bool(!thread.resolved)])
        if await desk.collaborate(c) {refresh(thread.resolved ? "Question reopened.":"Question resolved.")}
    }
}
