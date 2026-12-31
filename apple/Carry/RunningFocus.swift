import SwiftUI

struct RunningFocus:View {
    @Bindable var desk:Desk
    let timer:FocusRecord
    @FocusState.Binding var field:FocusField?
    private var writing:FocusDraft? {desk.book.editingFocus(timer)}
    private var progress:String {writing?.progress ?? timer.progress}
    private var next:String {writing?.next ?? timer.next}
    @State private var confirmEnd=false
    @State private var adjust=false
    @Environment(\.dynamicTypeSize) private var size
    @Environment(\.accessibilityVoiceOverEnabled) private var voiceOver
    @ScaledMetric(relativeTo:.largeTitle) private var timerSize:CGFloat=65
    private var stack:AnyLayout {
        size.isAccessibilitySize ? AnyLayout(VStackLayout(spacing:12)):AnyLayout(HStackLayout(spacing:12))
    }
    private var controls:Bool {timer.device==desk.book.focusDevice && timer.released != true}
    private var waiting:Bool {desk.book.heldFocus != nil || desk.book.focus.waiting.contains{$0.call.command.kind.handoff}}
    private var allowed:Bool {progress.utf16.count<=500 && next.utf16.count<=500}
    private func record(_ kind:FocusControl.Kind) {
        field=nil
        desk.focusControl(.init(kind:kind,progress:progress,next:next))
    }
    var body:some View {
        Section {
            TimelineView(.periodic(from:.now,by:1)){_ in
                let clock=desk.book.focusTime(for:timer)
                let ended=timer.ended(at:clock.at)
                let region=desk.book.region
                VStack(spacing:14) {
                    Text(timer.program.goal).font(.title3.weight(.medium)).multilineTextAlignment(.center).accessibilityIdentifier("Focus outcome")
                    let label=region.label(timer.limit==0 ? "Elapsed":"Remaining")
                    let spoken=timer.spokenTime(at:clock.at,region:region)
                    Label(region.label(ended ? "Interval ended":timer.paused ? "Paused":timer.phase.title),
                          systemImage:ended ? "checkmark.circle":timer.paused ? "pause.circle":timer.phase == .work ? "timer":"cup.and.saucer")
                        .foregroundStyle(Color.accentColor).accessibilityAddTraits(.isHeader)
                    Text(timer.time(at:clock.at)).font(.system(size:min(timerSize,92),weight:.medium,design:.rounded))
                        .monospacedDigit().lineLimit(1).minimumScaleFactor(0.32)
                        .environment(\.layoutDirection,.leftToRight)
                        .accessibilityLabel(label).accessibilityValue(spoken)
                    if voiceOver {
                        Button("Read timer",systemImage:"speaker.wave.2") {
                            UIAccessibility.post(notification:.announcement,argument:label+" · "+spoken)
                        }.buttonStyle(.bordered)
                    }
                    if timer.limit>0 {
                        ProgressView(value:Double(timer.elapsed(at:clock.at)),total:Double(timer.limit)).accessibilityHidden(true)
                    }
                    if clock.uncertain && controls {
                        Text("The device clock changed. Check the time before adjusting the timer. The current reading uses the measured interval.")
                        Button("Review device time"){adjust=true}
                    } else if controls {
                        stack {
                            if !ended {
                                Button(region.label(timer.paused ? "Resume":"Pause"),systemImage:timer.paused ? "play.fill":"pause.fill"){
                                    desk.focusControl(.init(kind:timer.paused ? .resume:.pause))
                                }.buttonStyle(.borderedProminent).accessibilityIdentifier(timer.paused ? "Resume focused work":"Pause focused work")
                            }
                            if timer.limit>0 {
                                Button("+5 min"){desk.focusControl(.init(kind:.extend,minutes:5))}.buttonStyle(.bordered)
                            }
                        }.disabled(waiting).controlSize(.large)
                        if ended {Text("You decide when to continue. Your task is still open.").font(.callout)}
                    }
                }.padding(.vertical,15).frame(maxWidth:.infinity)
                    .onChange(of:ended){_,ended in
                        if ended && controls {UIAccessibility.post(notification:.announcement,argument:region.label("Interval ended"))}
                    }
            }
            if let task=desk.book.focusTask(timer.program) {
                if task.value.title != timer.program.goal {Text(task.value.title).font(.headline)}
                FocusPassage(desk:desk,space:task.space,source:timer.source)
                if let note=task.value.note,let material=desk.book.note(note),material.space==task.space {
                    Button(material.title,systemImage:"doc.text"){desk.select(note);desk.panel=nil}
                }
            }
        }.listRowBackground(Color.paper)
            .confirmationDialog("Use the time shown by this device?",isPresented:$adjust,titleVisibility:.visible) {
                Button("Use device time") {desk.changeBook{$0.focus.anchor = .now}}
                    .disabled(FocusAnchor.now.wall<timer.since)
            } message:{Text("A clock change can add or remove time. Correct device settings first if the date or time looks wrong. Paused time stays paused.")}
        if controls {
            Section {
                TextField("Progress and open questions",text:Binding(get:{progress},set:{desk.typeInFocus(timer,progress:$0)}),axis:.vertical)
                    .lineLimit(1...6).accessibilityIdentifier("focus.progress")
                    .focused($field,equals:.progress)
                TextField("Next step",text:Binding(get:{next},set:{desk.typeInFocus(timer,next:$0)}),axis:.vertical)
                    .lineLimit(1...4).accessibilityIdentifier("focus.next")
                    .focused($field,equals:.next)
                if writing != nil,desk.stored {
                    Label("Draft on this device",systemImage:"internaldrive").font(.footnote).foregroundStyle(.secondary)
                }
                if !allowed {Text("Keep each answer within 500 characters.").foregroundStyle(.secondary)}
                Button("Save checkpoint"){record(.checkpoint)}.disabled(!allowed || !desk.stored)
                Button(timer.phase == .work ? "Take a break":"Return to work",systemImage:timer.phase == .work ? "cup.and.saucer":"play"){
                    record(.advance)
                }.disabled(!allowed)
                Button("End session"){confirmEnd=true}.disabled(!allowed)
            } header:{
                Text(timer.phase == .work ? "Checkpoint":"Rest and review")
            } footer:{
                Text("Recorded \(FocusRecord.duration(timer.workTime)) of work and \(FocusRecord.duration(timer.restTime)) of breaks before this interval.")
            }.disabled(waiting)
                .confirmationDialog("Save your progress and stop the timer?",isPresented:$confirmEnd,titleVisibility:.visible) {
                    Button("Finish session"){record(.finish)}
                } message:{Text("Mark the task complete separately in session history.")}
        }
        FocusCheckpoints(desk:desk,item:timer)
        if desk.account != nil {FocusTransfer(desk:desk,timer:timer,controls:controls)}
    }
}

private struct FocusTransfer:View {
    @Bindable var desk:Desk
    let timer:FocusRecord
    let controls:Bool
    @State private var takeOver=false
    private func label(_ id:String)->String {desk.account?.devices.first(where:{$0.id==id})?.label ?? "another device"}
    var body:some View {
        Section {
            if timer.released==true {
                Text("The previous device signed out. This timer is paused.")
                Button("Take over here"){takeOver=true}
            } else if controls {
                if let offer=timer.offer {
                    Text("Waiting for \(label(offer.to)) until \(offer.until.asDate.formatted(date:.omitted,time:.standard)). This device keeps control until they accept.")
                    Button("Cancel transfer"){desk.focusControl(.init(kind:.cancel))}
                } else {
                    let peers=(desk.account?.devices ?? []).filter{$0.id != timer.device && ["iPhone","iPad"].contains($0.label)}
                    if peers.isEmpty {Text("Sign in on another iPhone or iPad to transfer control.")}
                    ForEach(peers) {peer in
                        Button("Offer to \(peer.label) · \(peer.seen.asDate.formatted(.relative(presentation:.named)))"){
                            desk.focusControl(.init(kind:.offer,to:peer.id))
                        }
                    }
                    if let event=timer.log.last,["timeout","decline","unavailable"].contains(event.kind) {
                        Text(event.kind=="timeout" ? "The offer expired. You still have control.":"The other device didn’t accept. You still have control.")
                    }
                }
            } else {
                Text("\(label(timer.device)) controls this session. You’re seeing its last synced state.")
                if !timer.progress.isEmpty {Text(timer.progress)}
                if !timer.next.isEmpty {Text("Next · "+timer.next)}
                if timer.offer?.to==desk.account?.device {
                    Button("Accept transfer"){takeOver=true}
                    Button("Decline transfer"){desk.focusControl(.init(kind:.decline))}
                }
            }
        } header:{Text("Transfer")} footer:{
            if desk.offline {Text("Reconnect to check who controls the timer.")}
        }
        .disabled(desk.offline || desk.busy || !desk.book.focus.waiting.isEmpty)
        .confirmationDialog("Take control here?",isPresented:$takeOver,titleVisibility:.visible) {
            Button("Take control"){desk.focusControl(.init(kind:timer.released==true ? .recover:.accept))}
        } message:{Text("An offline device may still show an old timer or alert until it reconnects.")}
    }
}
