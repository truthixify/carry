import SwiftUI

struct PracticeView:View {
    @Bindable var desk:Desk
    @State private var create=false
    @State private var time=15
    @State private var limit=3
    @State private var early=false
    @State private var plan=false
    private var cards:[PracticeCard] {
        desk.book.practiceCards.filter{desk.practiceSpace==nil || $0.space==desk.practiceSpace}.sorted(by:PracticePlan.priority)
    }
    private var pending:[LessonPost] {
        desk.book.school.pending.filter{$0.call.action=="practice" && (desk.practiceSpace==nil || $0.call.space==desk.practiceSpace) &&
            desk.book.note($0.call.note)?.space==$0.call.space}
    }
    var body:some View {
        Form {
            if !desk.message.isEmpty || !desk.stored {Notice(desk:desk)}
            if let id=desk.practiceSelection {
                Button("All practice",systemImage:"chevron.left"){desk.practiceSelection=nil}
                if let session=desk.book.school.session {progress(session)}
                if let post=desk.book.waitingLesson(id) {LessonWaiting(desk:desk,pending:post)}
                if let c=desk.book.card(id) {
                    PracticeDetail(desk:desk,card:c).id(c.id)
                } else if desk.book.waitingLesson(id)==nil {
                    Text("This question is unavailable. Check the current project.")
                    KeptWork(desk:desk,action:"practice",target:id)
                }
            } else {
                Section {
                    if let account=desk.account,account.spaces.count>1 {
                        Picker("Project",selection:$desk.practiceSpace) {
                            Text("All projects").tag(nil as String?)
                            ForEach(account.spaces){p in Text(p.title).tag(Optional(p.id))}
                        }
                    }
                    Button("Make practice",systemImage:"plus"){create=true}
                } footer:{
                    if cards.isEmpty {Text("Choose a saved passage or a Lost Here explanation. Use Second Try for a loop exercise.")}
                }
                if let session=desk.book.school.session {progress(session)}
                else if !cards.isEmpty {start}
                if !pending.isEmpty {
                    Section("Saved on this device") {
                        ForEach(pending){post in
                            Button{desk.practiceSelection=post.target}label:{
                                Label(post.problem ?? desk.book.note(post.call.note)?.title.noteTitle ?? "Waiting for sync",
                                      systemImage:post.problem==nil ? "arrow.triangle.2.circlepath":"exclamationmark.circle")
                            }
                        }
                    }
                }
                if !cards.isEmpty {
                    DisclosureGroup("Revision plan",isExpanded:$plan) {
                        if plan {StudyCalendar(desk:desk,minutes:time)}
                    }
                    let available=cards.filter{desk.book.waitingLesson($0.id)==nil && $0.eligible(in:desk.book)}
                    list("Due now",available.filter{$0.next<=Date().alertMS})
                    list("Later",available.filter{$0.next>Date().alertMS}.sorted{$0.next<$1.next})
                    list("Check before studying",cards.filter{!$0.eligible(in:desk.book) && $0.state != "excluded"})
                    list("Excluded",cards.filter{$0.state=="excluded"})
                }
                KeptWork(desk:desk,action:"practice",target:nil)
            }
        }
        .sheet(isPresented:$create){PracticeComposer(desk:desk)}
        .refreshable {await desk.refresh()}
    }
    @ViewBuilder private var start:some View {
        let picks=desk.book.practiceSet(space:desk.practiceSpace,minutes:time,count:limit,early:early)
        let stop=picks.stop(in:desk.book)
        Section {
            if stop<picks.plannedEnd {
                LabeledContent("Free before the next commitment",value:Duration.seconds(max(0,Int(stop.timeIntervalSince(picks.started)))).formatted(.time(pattern:.minuteSecond)))
                Text("Practice fits around your calendar. Scheduled times stay unchanged.").font(.footnote)
            }
            Stepper("Up to \(time) minutes",value:$time,in:5...60,step:5)
            Stepper("Up to \(limit) questions",value:$limit,in:1...20)
            Toggle("Include later reviews",isOn:$early)
            Button("Start session · \(picks.selected.count)",systemImage:"play.fill") {
                let chosen=desk.book.practiceSet(space:desk.practiceSpace,minutes:time,count:limit,early:early)
                if let first=chosen.current(desk.book,now:Date()),desk.changeBook({$0.school.session=chosen}) {
                    desk.practiceSelection=first.id
                }
            }.disabled(picks.selected.isEmpty)
        } header:{Text("Short session")} footer:{
            Text(picks.selected.isEmpty ? "No questions are due that fit here. You can include later reviews.":"Earlier exams and recent misses come first. The session stays on this device.")
        }
    }
    private func progress(_ s:PracticeSession)->some View {
        Section("This session") {
            let end=s.stop(in:desk.book)
            if end<s.plannedEnd {LabeledContent("Calendar limit",value:end.formatted(date:.omitted,time:.shortened))}
            TimelineView(.periodic(from:.now,by:1)){clock in
                let next=s.current(desk.book,now:clock.date,end:end)
                let left=min(s.remaining(clock.date),max(0,Int(ceil(end.timeIntervalSince(clock.date)))))
                let current=s.selected.firstIndex{$0.card==next?.id}
                let position=current.map{"Question \($0+1) of \(s.selected.count)"} ?? (left==0 ? "Time is up":"No more available questions")
                VStack(alignment:.leading,spacing:8) {
                    Text(position+" · "+String(format:"%d:%02d",left/60,left%60)).monospacedDigit().font(.subheadline)
                    if let next {
                        if next.id==desk.practiceSelection {
                            Button("Pass for this session"){
                                if desk.changeBook({$0.school.session?.skipped.append(next.id)}) {
                                    desk.practiceSelection=desk.book.school.session?.current(desk.book,now:Date())?.id
                                }
                            }
                        } else {Button("Next question"){desk.practiceSelection=next.id}}
                    } else {
                        Text("Saved answers stay in Practice. Changed material returns for review.").font(.footnote)
                    }
                }.buttonStyle(.borderless)
            }
            PracticeSessionDetails(desk:desk,session:s)
            Button("End session"){if desk.changeBook({$0.school.session=nil}) {desk.practiceSelection=nil}}
        }
    }
    @ViewBuilder private func list(_ label:String,_ items:[PracticeCard])->some View {
        if !items.isEmpty {
            Section(label){
                ForEach(items){c in
                    Button{desk.practiceSelection=c.id}label:{
                        VStack(alignment:.leading,spacing:4) {
                            Text(c.name).foregroundStyle(.primary)
                            Text((desk.account?.spaces.first{$0.id==c.space}?.title ?? "")+" · "+c.summary)
                            if c.state=="active" {Text(c.dueText+" · \(c.minutes) min")}
                        }.font(.subheadline).foregroundStyle(.secondary)
                    }.buttonStyle(.plain)
                }
            }
        }
    }
}
private struct StudyCalendar:View {
    @Bindable var desk:Desk
    let minutes:Int
    var body:some View {
        let plan=PracticePlan(desk.book,minutes:minutes,space:desk.practiceSpace)
        Text("Next 14 days · \(minutes) minutes a day. Suggestions use your study hours and open time. Exams stay in place.")
            .font(.footnote).foregroundStyle(.secondary)
        ForEach(plan.work){piece in
            let c=piece.card
            Button{desk.practiceSelection=c.id}label:{
                VStack(alignment:.leading,spacing:5){
                    Text(c.name+" · \(c.minutes) min")
                    Text(piece.time.formatted(date:.abbreviated,time:.shortened))
                    if piece.overdue {Text("Missed review · moved to available time")}
                    if let deadline=c.deadline {Text("Exam · "+deadline.asDate.formatted())}
                    Text(c.reason).font(.footnote).foregroundStyle(.secondary)
                }
            }
        }
        ForEach(plan.unplaced){c in
            Button("No time for "+c.name+" · check plan"){desk.practiceSelection=c.id}
        }
        if plan.work.isEmpty && plan.unplaced.isEmpty {Text("No active reviews in this window.")}
        Button("Review calendar"){desk.panel = .calendar}
    }
}
struct KeptWork:View {
    @Bindable var desk:Desk
    let action:String
    let target:String?
    @State private var remove:LessonPost?
    var body:some View {
        let copies=desk.book.keptLessons(action).filter{target==nil || $0.target==target}
        if !copies.isEmpty {
            Section("Kept here · needs review") {
                ForEach(copies){post in
                    DisclosureGroup(desk.book.note(post.call.note)?.title.noteTitle ?? "Saved copy") {
                        Text(post.problem ?? "This change was set aside.")
                        LessonChoice(post:post)
                        if let value=post.call.command["prompt"]?.string {Text(value).textSelection(.enabled)}
                        if let value=post.call.command["expected"]?.string {Text(value).textSelection(.enabled)}
                        if let value=post.call.command["answer"]?.string {Text(value).textSelection(.enabled)}
                        if desk.book.marker(post.target) != nil {Button("Open current marker"){desk.showLecture(marker:post.target)}}
                        if desk.book.card(post.target) != nil {Button("Open current question"){desk.showPractice(card:post.target)}}
                        Button("Delete local copy",role:.destructive){remove=post}
                    }
                }
            }.confirmationDialog("Delete this local copy?",isPresented:Binding(get:{remove != nil},set:{if !$0 {remove=nil}}),presenting:remove){post in
                Button("Delete local copy",role:.destructive){desk.changeBook{$0.school.held?.removeAll{$0.id==post.id}}}
            }
        }
    }
}
struct LessonChoice:View {
    let post:LessonPost
    var body:some View {
        if let choice=post.call.command["choice"]?.object {PracticeResponse(choice:choice)}
        if let check=post.check {
            Text("On this device · "+check.outcome.capitalized).font(.headline)
            if let tests=check.checks {LoopProof(tests:tests)}
        }
    }
}
