import SwiftUI

struct ShortAlternatives:View {
    @Bindable var desk:Desk
    let run:ShortSession
    let now:Date
    @State private var changed=false
    var body:some View {
        let choices=run.alternatives(in:desk.book,offline:desk.offline,at:now)
        if !choices.isEmpty {
            DisclosureGroup("Another task") {
                ForEach(choices){choice in
                    Button {
                        let offline=desk.offline
                        changed = !desk.changeBook{try $0.chooseShortWork(choice,offline:offline)}
                    } label:{
                        VStack(alignment:.leading,spacing:3) {
                            Text(choice.item.prompt).multilineTextAlignment(.leading)
                            Text(choice.item.title.noteTitle+" · "+FocusRecord.duration(Int64(choice.seconds)*1000))
                                .font(.caption).foregroundStyle(.secondary)
                        }
                    }
                }
                Text("Your answer stays in this list. You can come back to it.")
                    .font(.footnote).foregroundStyle(.secondary)
            }
        } else if run.turns.filter({$0.result == .ready}).count>1 {
            Text("No other item fits right now. Try changing the input or finish with your draft saved.")
                .font(.callout).foregroundStyle(.secondary)
        }
        if changed {Text("That option changed. Check the list again.")}
    }
}

struct ShortTimeMenu:View {
    let run:ShortSession
    let choose:(Int)->Void
    @State private var choices:[Int]=[]
    @State private var showing=false

    var body:some View {
        // Only the clock ticks. Keep the presented choices stable until
        // the user picks a duration, then validate against the actual time.
        TimelineView(.periodic(from:.now,by:1)){clock in
            let left=run.remaining(clock.date)
            if left>60 {
                Button {
                    let available=run.remaining(Date())
                    choices=[1,2,3,5,7,10,15,30].filter{$0*60<available}
                    showing = !choices.isEmpty
                } label:{
                    HStack(spacing:5) {
                        Text(FocusRecord.duration(Int64(left)*1000)).monospacedDigit()
                        Image(systemName:"chevron.down").font(.caption)
                    }.frame(minHeight:44).contentShape(Rectangle())
                }
                .buttonStyle(.borderless)
                .accessibilityLabel("Less time")
                .accessibilityValue("\(left) seconds left")
                .accessibilityIdentifier("spare.time")
            } else {
                Text(FocusRecord.duration(Int64(left)*1000)).monospacedDigit()
                    .accessibilityLabel("\(left) seconds left")
            }
        }
        .confirmationDialog("Less time",isPresented:$showing,titleVisibility:.visible) {
            ForEach(choices,id:\.self){minutes in
                Button {choose(minutes*60)} label:{
                    Text(Duration.seconds(minutes*60).formatted(.units(allowed:[.minutes],width:.wide)))
                }
            }
            Button("Cancel",role:.cancel){}
        }
    }
}

struct ShortPassage:View {
    @Bindable var desk:Desk
    let item:ShortItem
    let offline:Bool
    var body:some View {
        if item.visible(in:desk.book),let note=desk.book.note(item.note) {
            if item.format == .headline && item.title != note.title {
                LabeledContent("Original title",value:item.title.noteTitle)
                LabeledContent("Current title",value:note.title.noteTitle)
            }
            if note.revision != item.revision {
                if let now=note.textBlock(item.block)?.text {
                    if now != item.source {
                        Text("Current paragraph").font(.headline)
                        Text(now).font(.system(.body,design:.serif)).textSelection(.enabled)
                    }
                } else {Text("That paragraph is no longer in this note.")}
                Text("Your answer will refer to the version you started with. Review changes before applying them.")
                    .font(.footnote).foregroundStyle(.secondary)
            }
            if let claim=item.sourceClaim(in:desk.book) {
                if let current=claim.after,claim.current != item.evidence?["revision"]?.string {
                    LabeledContent("Current reading",value:current.label)
                }
                if let decision=claim.decision,desk.decisions.contains(where:{$0.id==decision && $0.space==item.space}) {
                    Button("Compare citation"){desk.inbox(decision)}
                }
                if !offline,let space=desk.account?.spaces.first(where:{$0.id==item.space}),
                   let file=item.evidence?["file"]?.string,let revision=item.evidence?["revision"]?.string,
                   let digest=item.citedDigest ?? (claim.cited==revision ? claim.beforeDigest:nil),
                   desk.account?.library?.files?.contains(where:{$0.space==space.id && $0.file==file})==true {
                    NavigationLink("Open cited file"){SourceReader(desk:desk,space:space,file:file,initial:revision,digest:digest)}
                }
            }
            if let question=item.question?["id"]?.string,!offline {
                Button("Open original question"){
                    guard item.visible(in:desk.book) else {return}
                    desk.select(item.note)
                    desk.focusedDiscussion=question
                    desk.panel = .feedback
                }
            }
        }
    }
}
