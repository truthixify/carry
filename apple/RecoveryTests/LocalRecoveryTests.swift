#if !targetEnvironment(simulator) || !DEBUG || !CARRY_RECOVERY
#error("These checks require CarryRecovery on a dedicated simulator.")
#endif
import XCTest
import AVFAudio
@testable import Carry

private final class MemoryVault:SessionVault {
    private var saved:Data?
    func session() throws ->Session? {
        try saved.map {try JSONDecoder().decode(Session.self,from:$0)}
    }
    func replace(with session:Session?) throws {
        saved=try session.map {try JSONEncoder().encode($0)}
    }
}

// Run using tests/native/apple-recovery.ts. No Keychain or personal notes.
final class LocalRecoveryTests:XCTestCase {
    let folder=FileManager.default.temporaryDirectory.appending(path:newID())
    private let vault=MemoryVault()
    var files:DeviceStore {DeviceStore(directory:folder)}
    let original="Survey the west bank."
    let second="Survey the west bank. Measure at noon."
    override func setUpWithError() throws {
        continueAfterFailure=false
        XCTAssertEqual(Service.defaultOrigin,"http://127.0.0.1:42773")
        XCTAssertEqual(SignInSession.identity,"development")
        try files.remember(.local)
    }
    override func tearDownWithError() throws {
        if FileManager.default.fileExists(atPath:folder.path) {try FileManager.default.removeItem(at:folder)}
    }

    @MainActor func enter(_ desk:Desk,copy:Bool?=nil) async throws {
        XCTAssertEqual(desk.label,ProcessInfo.processInfo.environment["CARRY_RECOVERY_LABEL"])
        desk.signIn()
        let until=Date().addingTimeInterval(10)
        while desk.busy && Date()<until {try await Task.sleep(for:.milliseconds(20))}
        XCTAssertFalse(desk.busy)
        if let copy {
            XCTAssertNotNil(desk.entrance)
            XCTAssertNil(desk.session)
            XCTAssertNil(try vault.session())
            await desk.confirmEntrance(copy:copy)
        }
        XCTAssertNotNil(desk.session)
        XCTAssertEqual(desk.account?.identity,"development")
        XCTAssertFalse(desk.locked)
    }

    @MainActor func testPhoneCopiesSavesAndReopens() async throws {
        let desk=Desk(files:files,vault:vault)
        desk.edit(title:"Reeds",text:original)
        let guestID=try XCTUnwrap(desk.book.selected)
        try await enter(desk,copy:true)
        XCTAssertNotEqual(desk.book.selected,guestID)
        XCTAssertEqual(desk.book.text,original)
        XCTAssertEqual(desk.account?.notes.count,0)
        await desk.save()
        XCTAssertEqual(desk.book.current?.revision,1)
        let again=Desk(files:files,vault:vault)
        XCTAssertEqual(again.session,desk.session)
        XCTAssertEqual(again.book.text,original)
        XCTAssertFalse(again.signingInHere)
        await again.signOut()
        XCTAssertTrue(again.locked)
        XCTAssertTrue(desk.locked)
        again.openLocal()
        XCTAssertEqual(again.book.selected,guestID)
        XCTAssertEqual(again.book.text,original)
    }

    @MainActor func testTabletDeclinesCopyAndRecoversLostReceipt() async throws {
        let desk=Desk(files:files,vault:vault)
        desk.edit(title:"Unshared",text:"Keep here")
        try await enter(desk,copy:false)
        XCTAssertEqual(desk.book.text,original)
        XCTAssertEqual(try files.read(nil).text,"Keep here")
        desk.edit(text:second)
        await desk.save()
        let queued=try XCTUnwrap(desk.book.local?.pending)
        XCTAssertEqual(queued.base,1)
        let again=Desk(files:files,vault:vault)
        XCTAssertEqual(again.book.local?.pending,queued)
        XCTAssertEqual(again.book.text,second)
        for _ in 0..<30 where again.book.local?.pending != nil {
            try await Task.sleep(for:.milliseconds(200))
            await again.refresh(quiet:true)
        }
        XCTAssertNil(again.book.local?.pending)
        XCTAssertEqual(again.account?.notes.count,1)
        XCTAssertEqual(again.book.current?.revision,2)
        XCTAssertEqual(again.book.text,second)
        XCTAssertEqual(try files.read(nil).text,"Keep here")
    }

    @MainActor func testPhoneReopensAndRevokesTablet() async throws {
        let desk=Desk(files:files,vault:vault)
        try await enter(desk)
        XCTAssertEqual(desk.book.current?.revision,2)
        XCTAssertEqual(desk.book.text,second)
        let active=try XCTUnwrap(desk.session)
        let pad=try XCTUnwrap(desk.account?.devices.first(where:{$0.label=="iPad"}))
        _=try await Service.shared.post(Call(action:"revoke",owner:active.owner,device:pad.id),at:active.origin,token:active.token)
        await desk.refresh()
        XCTAssertEqual(desk.account?.devices.map(\.label),["iPhone"])
        await desk.signOut()
        XCTAssertTrue(desk.locked)
    }

    @MainActor func testPhoneCreatesCalendar() async throws {
        let desk=Desk(files:files,vault:vault)
        try await enter(desk)
        let owner=try XCTUnwrap(desk.session?.owner),project=newID()
        await desk.perform(Call(action:"space",owner:owner,operation:newID(),space:project,title:"Hydrology"))
        let start=AgendaStamp(day:"2027-03-01",zone:"America/New_York",minute:540)
        let series=AgendaValue(kind:.class,title:"Survey lab",start:start,minutes:55,
                               fixed:true,reminders:[15],rule:AgendaRule(count:8))
        let study=AgendaValue(kind:.task,title:"Review readings",start:start.shifted(days:1)!,minutes:50,
                              due:AgendaStamp(day:"2027-03-05",zone:"Asia/Tokyo",minute:750))
        let day=AgendaValue(kind:.task,title:"Read",start:AgendaStamp(day:"2027-03-12",zone:"Africa/Lagos"))
        let exam=AgendaValue(kind:.exam,title:"Field assessment",start:start.shifted(days:3)!,fixed:true)
        XCTAssertTrue(desk.scheduleEntries([series,study,day,exam].map{.set($0,space:project)}))
        try await waitForCalendar(desk)
        XCTAssertEqual(desk.account?.library?.calendar?.count,4)
        let entry=try XCTUnwrap(desk.book.events.first{$0.repeating})
        let occurrence=try XCTUnwrap(entry.occurrence(0,in:.gmt))
        XCTAssertTrue(desk.scheduleEntries([.mark(.done,occurrence,next:"Label samples")]))
        try await waitForCalendar(desk)
        await desk.signOut()
    }

    @MainActor func testPhoneReopensCalendar() async throws {
        let desk=Desk(files:files,vault:vault)
        try await enter(desk)
        let zone=TimeZone(identifier:"America/New_York")!
        let entries=desk.book.events
        let lecture=try XCTUnwrap(entries.first{$0.repeating})
        XCTAssertEqual(lecture.occurrence(0,in:zone)?.progress?.next,"Label samples")
        XCTAssertEqual(lecture.occurrence(1,in:zone)?.state,.skipped)
        XCTAssertEqual(lecture.occurrence(2,in:zone)?.value.start.minute,580)
        XCTAssertEqual(lecture.occurrence(7,in:zone)?.value.reminders,[15])
        XCTAssertNil(lecture.occurrence(8,in:zone))
        let task=try XCTUnwrap(entries.first{$0.segments.first?.value.title=="Review readings"})
        XCTAssertEqual(task.segments.first?.value.start.day,"2027-03-03")
        XCTAssertEqual(task.segments.first?.value.start.minute,605)
        XCTAssertEqual(task.segments.first?.value.start.zone,zone.identifier)
        XCTAssertEqual(task.segments.first?.value.minutes,50)
        let busy=try XCTUnwrap(entries.first{$0.segments.first?.value.private==true})
        XCTAssertEqual(busy.segments.first?.value.start.minute,540)
        XCTAssertEqual(busy.segments.first?.value.minutes,60)
        XCTAssertFalse(try XCTUnwrap(task.occurrence(0,in:zone)).overlaps(try XCTUnwrap(busy.occurrence(0,in:zone))))
        XCTAssertEqual(task.segments.first?.value.due,AgendaStamp(day:"2027-03-05",zone:"Asia/Tokyo",minute:750))
        XCTAssertEqual(desk.account?.spaces.first?.details.tasks.count,2)
        let exam=try XCTUnwrap(entries.first{$0.segments.first?.value.kind == .exam})
        XCTAssertEqual(exam.segments.first?.value.start.minute,540)
        XCTAssertTrue(exam.segments.first?.value.fixed==true)
        var reminders=AgendaDraft(task,try XCTUnwrap(task.occurrence(0,in:zone)),scope:.once)
        reminders.value.reminders=[30]
        reminders.value.title="Review readings together"
        XCTAssertTrue(desk.scheduleEntries([reminders.command]))
        try await waitForCalendar(desk)
        await desk.signOut()
    }

    @MainActor func testPhoneReopensRestoredTimeWithItsNewReminder() async throws {
        let desk=Desk(files:files,vault:vault)
        try await enter(desk)
        let task=try XCTUnwrap(desk.book.events.first{$0.segments.first?.value.title=="Review readings together"})
        let slot=try XCTUnwrap(task.segments.first?.value)
        XCTAssertEqual(slot.start,AgendaStamp(day:"2027-03-03",zone:"America/New_York",minute:540))
        XCTAssertEqual(slot.due,AgendaStamp(day:"2027-03-05",zone:"Asia/Tokyo",minute:750))
        XCTAssertEqual(slot.reminders,[30])
        XCTAssertEqual(slot.minutes,50)
        let busy=try XCTUnwrap(desk.book.events.first{$0.segments.first?.value.private==true})
        XCTAssertEqual(busy.version,1)
        XCTAssertEqual(busy.segments.first?.value.start,slot.start)
        await desk.signOut()
    }

    @MainActor private func focusSettles(_ desk:Desk,until condition:@MainActor ()->Bool = {true}) async throws {
        let deadline=Date().addingTimeInterval(14)
        repeat {
            if !desk.busy && desk.book.focus.waiting.isEmpty && condition() {return}
            if desk.book.heldFocus != nil {break}
            try await Task.sleep(for:.milliseconds(120))
            if !desk.busy {await desk.refresh(quiet:true)}
        } while Date()<deadline
        XCTFail("No accepted timer control or peer after refresh")
    }

    @MainActor func testPhoneOffersRunningTimer() async throws {
        let desk=Desk(files:files,vault:vault)
        desk.edit(title:"Bend",text:original)
        try await enter(desk,copy:true)
        await desk.save()
        let note=try XCTUnwrap(desk.book.current)
        let item=AgendaValue(kind:.task,title:"Check scale",start:AgendaStamp(day:"2027-03-04",zone:"UTC",minute:555),note:note.id)
        XCTAssertTrue(desk.scheduleEntries([.set(item,space:note.space)]))
        try await waitForCalendar(desk)
        let task=try XCTUnwrap(desk.book.events.first?.occurrence(0,in:.current))
        var program=task.focusProgram
        program.mode = .open;program.work=0
        XCTAssertTrue(desk.focusControl(.init(kind:.start,program:program)))
        try await focusSettles(desk)
        XCTAssertTrue(desk.focusControl(.init(kind:.pause)))
        try await focusSettles(desk)
        XCTAssertEqual(try files.read(desk.session).timer?.paused,true)
        XCTAssertTrue(desk.focusControl(.init(kind:.resume)))
        try await focusSettles(desk){desk.account?.devices.contains{$0.label=="iPad"}==true}
        let pad=try XCTUnwrap(desk.account?.devices.first(where:{$0.label=="iPad"}))
        XCTAssertTrue(desk.focusControl(.init(kind:.offer,to:pad.id)))
        XCTAssertEqual(desk.book.timer?.device,desk.account?.device)
        try await focusSettles(desk){desk.book.focusHistory.first?.device==pad.id}
        XCTAssertEqual(desk.book.focusHistory.first?.device,pad.id)
        try await focusSettles(desk){desk.book.timer==nil}
        XCTAssertEqual(desk.book.focusHistory.first?.next,"Measure at noon")
        await desk.signOut()
    }

    @MainActor func testTabletReceivesRunningTimer() async throws {
        let desk=Desk(files:files,vault:vault)
        try await enter(desk)
        try await focusSettles(desk){desk.book.timer?.offer?.to==desk.account?.device}
        let originalOwner=try XCTUnwrap(desk.book.timer?.device)
        XCTAssertNotEqual(originalOwner,desk.account?.device)
        XCTAssertFalse(desk.focusControl(.init(kind:.pause)))
        XCTAssertTrue(desk.focusControl(.init(kind:.accept)))
        XCTAssertEqual(desk.book.timer?.device,originalOwner)
        try await focusSettles(desk)
        XCTAssertEqual(desk.book.timer?.device,desk.account?.device)
        XCTAssertTrue(desk.focusControl(.init(kind:.advance,progress:"Located marker",next:"Review map")))
        try await focusSettles(desk)
        XCTAssertEqual(desk.book.timer?.phase,.shortBreak)
        XCTAssertTrue(desk.focusControl(.init(kind:.advance,progress:"Read map",next:"Check unit")))
        try await focusSettles(desk)
        XCTAssertTrue(desk.focusControl(.init(kind:.finish,progress:"Confirmed feet",next:"Measure at noon")))
        try await focusSettles(desk)
        XCTAssertNil(desk.book.timer)
        XCTAssertEqual(desk.book.focusHistory.first?.intervals.map(\.phase),[.work,.shortBreak,.work])
        await desk.signOut()
    }

    @MainActor func testPhoneReturnsToFocusHistory() async throws {
        let desk=Desk(files:files,vault:vault)
        try await enter(desk)
        XCTAssertNil(desk.book.timer)
        let saved=try XCTUnwrap(desk.book.focusHistory.first)
        XCTAssertEqual(saved.next,"Measure at noon")
        XCTAssertEqual(saved.log.map(\.kind),["start","pause","resume","offer","accept","advance","advance","finish"])
        XCTAssertNotEqual(saved.log.first?.device,saved.log.last?.device)
        XCTAssertEqual(desk.book.note(saved.program.note)?.title,"Bend")
        let task=try XCTUnwrap(desk.book.focusTask(saved.program))
        XCTAssertEqual(task.state,.open)
        XCTAssertTrue(desk.scheduleEntries([.mark(.done,task,next:saved.next)]))
        try await waitForCalendar(desk)
        XCTAssertEqual(desk.book.focusTask(saved.program)?.state,.done)
        await desk.signOut()
    }

    @MainActor func testPhoneFinishesSevenMinuteList() async throws {
        let desk=Desk(files:files,vault:vault)
        desk.edit(title:"Findings",text:original)
        try await enter(desk,copy:true)
        await desk.save()
        let account=try XCTUnwrap(desk.account),note=try XCTUnwrap(desk.book.current)
        let block=try XCTUnwrap(note.textBlock()?.id)
        func make(_ format:ShortFormat,_ seconds:Int)throws->ShortItem {
            try XCTUnwrap(ShortItem(account:account,note:note,block:block,format:format,prompt:format.label,
                seconds:seconds,choices:["By the river","At the bend"],expected:"West bank"))
        }
        let absent=try make(.card,60),title=try make(.headline,120),explain=try make(.explanation,240)
        XCTAssertTrue(desk.changeBook{book in
            book.spare.items=[explain,absent,title]
            try book.planShortWork(ShortRequest(minutes:7,selected:[note.space]))
            book.spare.runs[0].complete(.skipped)
        })
        let session=try XCTUnwrap(desk.book.spare.active?.id)
        desk.editShortWork(title.id,session:session){$0.response="At the bend"}
        desk.shortAnswer(title.id,session:session,includeRecording:false)
        desk.editShortWork(explain.id,session:session){$0.response="By the river";$0.rewrite="Check the west bank by the river."}
        desk.shortAnswer(explain.id,session:session,includeRecording:false)
        try await focusSettles(desk){desk.book.spare.pending.isEmpty}
        let saved=try files.read(desk.session)
        XCTAssertNil(saved.spare.active)
        XCTAssertEqual(saved.spare.runs[0].turns.map(\.result),[.skipped,.submitted,.submitted])
        XCTAssertEqual(desk.decisions.count,2)
        XCTAssertEqual(desk.book.current?.title,"Findings")
        await desk.signOut()
    }

    @MainActor func testTabletAppliesTitleKeepsNewerParagraph() async throws {
        let desk=Desk(files:files,vault:vault)
        try await enter(desk)
        let title=try XCTUnwrap(desk.decisions.first{$0.effect["field"] == .string("title")})
        let body=try XCTUnwrap(desk.decisions.first{$0.id != title.id})
        desk.edit(text:second)
        await desk.save()
        let approved=await desk.decide(title.space,title.command("approve"))
        XCTAssertTrue(approved)
        let applied=await desk.decide(title.space,title.command("apply"))
        XCTAssertTrue(applied)
        XCTAssertEqual(desk.book.current?.title,"At the bend")
        XCTAssertEqual(desk.book.text,second)
        let reviewed=await desk.decide(body.space,body.command("approve"))
        XCTAssertTrue(reviewed)
        XCTAssertEqual(desk.decisions.first{$0.id==body.id}?.state,"changed")
        await desk.signOut()
    }

    @MainActor func testPhoneReopensChangedAnswer() async throws {
        let desk=Desk(files:files,vault:vault)
        try await enter(desk)
        let body=try XCTUnwrap(desk.decisions.first{$0.state=="changed"})
        XCTAssertEqual(body.before,original)
        XCTAssertEqual(body.proposal["answer"]?.object["response"],.string("By the river"))
        XCTAssertEqual(body.effect.bodyText,"Check the west bank by the river.")
        XCTAssertEqual(desk.book.current?.title,"At the bend")
        XCTAssertEqual(desk.book.text,second)
        let declined=await desk.decide(body.space,body.command("reject"))
        XCTAssertTrue(declined)
        XCTAssertEqual(desk.decisions.first{$0.id==body.id}?.proposal["answer"],body.proposal["answer"])
        await desk.signOut()
    }

    @MainActor func testPhoneSetsNotificationRoutes() async throws {
        let desk=Desk(files:files,vault:vault)
        desk.edit(title:"Field study",text:original)
        try await enter(desk,copy:true)
        try await setPhoneNotificationRoutes(desk,files:files)
    }
    @MainActor func testTabletArchivesWithoutResolvingAndSkipsOneWake() async throws {
        let desk=Desk(files:files,vault:vault)
        try await enter(desk)
        let plan=AlertPlan(desk.book)
        let alert=try XCTUnwrap(plan.events.first{$0.message?.source=="decision"})
        XCTAssertEqual(plan.prefs.mode(.job,alert.space),.muted)
        XCTAssertEqual(plan.prefs.mode(.question),.digest)
        let wake=try XCTUnwrap(plan.events.first{$0.family == .wake})
        XCTAssertFalse(wake.scope(plan.device))
        let revision=AlertPreferenceRevision(desk.book)
        let review=try XCTUnwrap(AlertPreferenceReview(plan.prefs,from:revision,in:desk.book))
        XCTAssertEqual(review.route(.wake).reason,"Another device is responsible")
        XCTAssertEqual(review.route(.job,space:alert.space).reason,"Muted")
        XCTAssertFalse(review.plan.events.first{$0.id==alert.id}?.read ?? true)
        XCTAssertTrue(desk.handleAlerts(.dismiss,refs:[alert.ref]))
        XCTAssertTrue(desk.handleAlerts(.archive,refs:[alert.ref]))
        XCTAssertTrue(desk.handleAlerts(.skip,refs:[wake.ref]))
        try await settleAlerts(desk)
        let mornings=plan.events.filter{$0.family == .wake}
        XCTAssertEqual(mornings.count,5)
        let second=try XCTUnwrap(mornings.dropFirst().first)
        let fourth=try XCTUnwrap(mornings.dropFirst(3).first)
        let schedule=try XCTUnwrap(desk.book.alerts.schedules.first)
        let editor=try XCTUnwrap(AlertEdit(schedule,ref:second.ref,single:true))
        var special=try XCTUnwrap(editor.initial)
        special.minute=490;special.title="Meet the group"
        XCTAssertTrue(desk.alertChange(try XCTUnwrap(editor.change(special,in:desk.book))))
        try await settleAlerts(desk)
        let revised=try XCTUnwrap(desk.book.alerts.schedules.first)
        XCTAssertEqual(revised.exceptions?.first?.spec,special)
        let from=try XCTUnwrap(AlertEdit(revised,ref:fourth.ref,single:false))
        var rest=try XCTUnwrap(from.initial)
        rest.minute=475
        XCTAssertEqual(rest.count,2)
        XCTAssertTrue(desk.alertChange(try XCTUnwrap(from.change(rest,in:desk.book))))
        try await settleAlerts(desk)
        XCTAssertFalse(desk.handleAlerts(.skip,refs:[second.ref]))
        XCTAssertTrue(desk.decisions[0].active)
        let saved=try files.read(desk.session)
        XCTAssertEqual(saved.alerts.marks.count,2)
        await desk.signOut()
    }
    @MainActor func testRevisitNotificationAfterRestart() async throws {
        let desk=Desk(files:files,vault:vault)
        try await enter(desk)
        let first=try checkRevisedWake(desk,restored:false)
        desk.openAlert(first)
        XCTAssertEqual(desk.panel,.decisions)
        XCTAssertEqual(desk.decisionID,desk.decisions.first?.id)
        try await settleAlerts(desk)
        XCTAssertTrue(desk.decisions[0].active)
        await desk.signOut()
    }

    @MainActor func testPhonePreparesVoiceQuestionWithTypedCorrection() async throws {
        let desk=Desk(files:files,vault:vault)
        desk.edit(title:"How many?",text:original)
        try await enter(desk,copy:true)
        await desk.save()
        let account=try XCTUnwrap(desk.account),n=try XCTUnwrap(desk.book.current)
        let key=try XCTUnwrap(n.textBlock()?.id)
        let item=try XCTUnwrap(ShortItem(account:account,note:n,block:key,format:.explanation,prompt:"Which count survived review?",seconds:60))
        XCTAssertTrue(desk.startVoice(item))
        let first=try quietTake(in:desk.voiceInbox,frames:11_025)
        let second=try quietTake(in:desk.voiceInbox,frames:22_050)
        XCTAssertTrue(desk.editVoice(item.id){v in
            try v.attachTake(first,retake:false)
            try v.addLine(VoiceLine(text:"Thirty.",by:"My first version",at:Date().alertMS,recording:first))
            v.turn.response="Thirty-eight."
            try v.addLine(VoiceLine(text:v.words,by:"My correction",at:Date().alertMS))
            v.turn.rewrite="The checked count was 38."
        })
        XCTAssertTrue(desk.editVoice(item.id){try $0.attachTake(second,retake:true)})
        let comparison=try XCTUnwrap(try files.read(desk.session).voice(item.id))
        XCTAssertEqual(comparison.takes,[first,second])
        XCTAssertEqual(comparison.lines.count,2)
        XCTAssertTrue(desk.chooseOtherTake(comparison))
        let selected=try XCTUnwrap(try files.read(desk.session).voice(item.id))
        XCTAssertEqual(selected.takes,[second,first])
        XCTAssertEqual(selected.words,"Thirty-eight.")
        XCTAssertEqual(selected.lines[0].recording,first)
        XCTAssertTrue(try desk.recoveredVoiceClips().isEmpty)
        let review=try selected.proposal(in:desk.book,linked:nil).command
        let json=try JSONEncoder().encode(review)
        for key in selected.takes {
            XCTAssertNil(json.range(of:Data(key.utf8)))
            let recording=try XCTUnwrap(desk.voiceInbox.shortRecording(key))
            let data=try Data(contentsOf:recording)
            XCTAssertNil(json.range(of:Data(data.base64EncodedString().utf8)))
        }
        XCTAssertNil(account.library?.speech)
        await desk.sendVoice(item.id)
        XCTAssertEqual(desk.decisions.count,1)
        XCTAssertNotNil(desk.book.voice(item.id)?.turn.decision)
        XCTAssertNil(desk.book.voice(item.id)?.pending)
        XCTAssertEqual(desk.book.text,original)
        await desk.signOut()
    }

    @MainActor func testTabletApprovesExactVoiceAnswer() async throws {
        let desk=Desk(files:files,vault:vault)
        try await enter(desk)
        let review=try XCTUnwrap(desk.decisions.first)
        let answer=try XCTUnwrap(review.proposal["answer"]?.object)
        XCTAssertEqual(answer["prompt"],.string("Which count survived review?"))
        XCTAssertEqual(answer["response"],.string("Thirty-eight."))
        XCTAssertEqual(answer["sources"],.list([]))
        XCTAssertNil(answer["clip"])
        XCTAssertNil(answer["voice"])
        XCTAssertEqual(review.before,original)
        XCTAssertEqual(review.effect.bodyText,"The checked count was 38.")
        XCTAssertTrue(desk.book.voiceDrafts.isEmpty)
        let approved=await desk.decide(review.space,review.command("approve"))
        XCTAssertTrue(approved)
        XCTAssertEqual(desk.book.text,original)
        let applied=await desk.decide(review.space,review.command("apply"))
        XCTAssertTrue(applied)
        XCTAssertEqual(desk.book.text,"The checked count was 38.")
        await desk.signOut()
    }

    @MainActor func testPhoneReceivesOneReviewedVoiceRevision() async throws {
        let desk=Desk(files:files,vault:vault)
        try await enter(desk)
        XCTAssertEqual(desk.book.text,"The checked count was 38.")
        XCTAssertEqual(desk.book.current?.revision,2)
        XCTAssertEqual(desk.decisions.count,1)
        XCTAssertEqual(desk.decisions.first?.state,"completed")
        XCTAssertEqual(desk.decisions.first?.proposal["answer"]?.object["response"],.string("Thirty-eight."))
        await desk.signOut()
    }

    @MainActor private func recall(_ desk:Desk,_ kind:String,_ fields:SectionBlock=[:]) async throws->MemoryPage {
        let call=MemoryCall(owner:desk.book.owner,version:desk.book.memory?.version ?? 0,kind:kind,fields:fields)
        let result=await desk.memoryCommand(call)
        return try XCTUnwrap(result,"Memory \(kind) failed. "+desk.message)
    }
    @MainActor func testPhonePinsExactPassageAndChoosesStudyLength() async throws {
        let desk=Desk(files:files,vault:vault)
        desk.edit(title:"Field report",text:"Thirty-eight responses near the river.")
        try await enter(desk,copy:true)
        await desk.save()
        let n=try XCTUnwrap(desk.book.current)
        let target=SharedTarget(space:n.space,note:n.id)
        let block=try XCTUnwrap(n.textBlock()?.id)
        let yesterday=Date().addingTimeInterval(-86400).alertMS
        let comment=target.command("question",[
            "anchor":.object(["block":.string(block),"revision":.int(n.revision),"start":.int(0),"end":.int(6),"quote":.string("Thirty")]),
            "imported":.object(["origin":.string("Page 4"),"label":.string("Supervisor"),"when":.int(Int(yesterday))]),
            "text":.string("Forty responses before duplicates were removed."),"publish":.bool(false)])
        let posted=await desk.collaborate(comment)
        XCTAssertTrue(posted)
        let matches=try await recall(desk,"exact",["query":.string("responses"),"spaces":.strings([n.space])])
        XCTAssertFalse(matches.catalog.connected)
        let rows=try XCTUnwrap(matches.results)
        XCTAssertEqual(rows.count,2)
        let hit=try XCTUnwrap(rows.first{$0.hit.kind=="note"})
        let dated=try XCTUnwrap(rows.first{$0.hit.kind=="comment"})
        XCTAssertEqual(dated.hit.at,yesterday)
        XCTAssertTrue(dated.hit.excerpt.match.contains("Forty responses"))
        var comparison=MemoryComparison()
        comparison.select(dated.id,from:rows)
        comparison.select(hit.id,from:rows)
        XCTAssertEqual(comparison.visible(rows).map(\.id),[dated.id,hit.id])
        comparison.select(dated.id,from:rows)
        XCTAssertEqual(comparison.visible(rows).map(\.id),[dated.id])
        desk.openMemory(dated,from:matches)
        XCTAssertEqual(desk.focusedDiscussion,dated.hit.thread)
        XCTAssertEqual(desk.panel,.feedback)
        desk.showMemory(space:n.space)
        desk.openMemory(hit,from:matches)
        XCTAssertEqual(desk.book.selected,n.id)
        XCTAssertEqual(desk.book.selections[n.id]?.start,hit.hit.start)
        XCTAssertEqual(desk.book.selections[n.id]?.length,"responses".utf16.count)
        desk.showMemory(space:n.space)
        XCTAssertEqual(hit.hit.excerpt.match,"Thirty-eight responses near the river.")
        XCTAssertEqual(hit.hit.note,n.id)
        XCTAssertEqual(hit.hit.revision,1)
        let pins=try await recall(desk,"pin",["link":.object(hit.link),"proof":.string(hit.proof),"days":.int(7)])
        XCTAssertEqual(pins.facts.count,1)
        let stored=try await recall(desk,"prefer",["space":.string(n.space),"minutes":.int(20)])
        XCTAssertEqual(stored.catalog.preference(n.space)?.minutes,20)
        XCTAssertEqual(try files.read(desk.session).memory?.preference(n.space)?.minutes,20)
        await desk.signOut()
    }
    @MainActor func testTabletInspectsOriginalAndExcludesProject() async throws {
        let desk=Desk(files:files,vault:vault)
        try await enter(desk)
        let n=try XCTUnwrap(desk.book.current)
        XCTAssertEqual(desk.book.memory?.preference(n.space)?.minutes,20)
        let page=try await recall(desk,"list")
        let fact=try XCTUnwrap(page.facts.first)
        let before=try await recall(desk,"inspect",["fact":.string(fact.id)])
        let hit=try XCTUnwrap(before.results?.first)
        XCTAssertTrue(before.valid(in:desk.book))
        XCTAssertEqual(hit.hit.block,n.textBlock()?.id)
        _=try await recall(desk,"prefer",["space":.string(n.space),"minutes":.int(25)])
        let after=try await recall(desk,"exclude",["space":.string(n.space),"excluded":.bool(true)])
        XCTAssertNil(after.catalog.preference(n.space))
        XCTAssertNil(after.facts[0].title)
        XCTAssertFalse(before.valid(in:desk.book))
        XCTAssertEqual(desk.book.text,"Thirty-eight responses near the river.")
        await desk.signOut()
    }
    @MainActor func testPhoneRechecksExclusionAndForgetsWithoutDeletingNote() async throws {
        let desk=Desk(files:files,vault:vault)
        try await enter(desk)
        let n=try XCTUnwrap(desk.book.current)
        XCTAssertTrue(desk.book.memory?.excluded.contains(n.space)==true)
        let none=try await recall(desk,"exact",["query":.string("responses"),"spaces":.strings([n.space])])
        XCTAssertTrue(none.results?.isEmpty==true)
        let restored=try await recall(desk,"exclude",["space":.string(n.space),"excluded":.bool(false)])
        XCTAssertEqual(restored.catalog.preference(n.space)?.minutes,25)
        let fact=try XCTUnwrap(restored.facts.first)
        let removed=try await recall(desk,"forget",["fact":.string(fact.id)])
        XCTAssertTrue(removed.facts.isEmpty)
        XCTAssertEqual(desk.book.current?.revision,1)
        XCTAssertEqual(desk.book.text,"Thirty-eight responses near the river.")
        await desk.signOut()
    }

    @MainActor func testPhoneRequestsTomorrow() async throws {
        let desk=Desk(files:files,vault:vault)
        desk.edit(title:"Research proposal",text:"Cedar | Designer | Submitted | 2026-11-14\nMaybe apply to Elm")
        try await enter(desk,copy:true);await desk.save()
        let n=try XCTUnwrap(desk.book.current)
        desk.showAsk(space:n.space,note:n.id)
        var lookup=try XCTUnwrap(desk.conversation)
        lookup.typeRequest("Find Designer")
        try lookup.ask(in:desk.book)
        desk.conversation=lookup
        let search=try XCTUnwrap(lookup.turns.last)
        let match=try XCTUnwrap(AskLookup(search,book:desk.book).matches.first)
        desk.focusOn(match,from:search)
        XCTAssertEqual(desk.conversation?.scope.selected,try XCTUnwrap(match.passage))
        desk.questionAboutSelection()
        XCTAssertEqual(desk.panel,.lecture)
        let local=try XCTUnwrap(desk.book.localMoment(desk.lectureSelection))
        XCTAssertEqual(local.value.selected(n),"Designer")
        XCTAssertTrue(desk.book.school.pending.isEmpty)
        XCTAssertEqual(desk.book.text,n.textBlock()?.text)
        let cal=Calendar.agenda(.current),today=cal.dayKey(Date())
        let stamp=AgendaStamp(day:today,zone:TimeZone.current.identifier,minute:540)
        let busy=AgendaValue(kind:.class,title:"Presentation",start:stamp.shifted(days:1)!,minutes:60,fixed:true)
        let write=AgendaValue(kind:.task,title:"Methods",priority:2,start:stamp,minutes:30,estimate:30,note:n.id)
        let read=AgendaValue(kind:.task,title:"Sources",start:stamp,minutes:25,estimate:25,note:n.id)
        XCTAssertTrue(desk.scheduleEntries([busy,write,read].map{.set($0,space:n.space)}))
        try await waitForCalendar(desk)
        XCTAssertEqual(desk.account?.library?.calendar?.count,3)
        desk.showAsk(space:n.space,note:n.id)
        var c=try XCTUnwrap(desk.conversation);c.text=AskIntent.examples[4]
        try c.ask(in:desk.book)
        let candidates=ApplicationLine.extract(desk.book,scope:c.scope)
        XCTAssertEqual(candidates.count,2)
        XCTAssertEqual(candidates.filter(\.included).map(\.organization),["Cedar"])
        desk.conversation?.visible=nil
        XCTAssertEqual(desk.book.text,n.textBlock()?.text)
        await desk.signOut()
    }
    @MainActor func testTabletMovesOnlyReviewedWork() async throws {
        let desk=Desk(files:files,vault:vault)
        try await enter(desk)
        XCTAssertTrue(desk.book.school.local.isEmpty)
        XCTAssertTrue(desk.book.school.pending.isEmpty)
        let n=try XCTUnwrap(desk.book.current)
        desk.showAsk(space:n.space)
        var c=try XCTUnwrap(desk.conversation)
        c.text=AskIntent.examples[2]
        try c.ask(in:desk.book);desk.conversation=c
        let turn=try XCTUnwrap(c.turns.last)
        XCTAssertEqual(turn.intent,.tomorrow)
        let plan=TomorrowPlan(desk.book,scope:c.scope,zone:turn.zone,now:turn.at)
        XCTAssertEqual(plan.offers.count,2)
        let answer=try XCTUnwrap(plan.offers.first{$0.item.value.title=="Methods"})
        XCTAssertTrue(desk.changeAgenda{b in try plan.move(answer.id,in:&b)})
        await desk.refresh();try await waitForCalendar(desk)
        let moved=try XCTUnwrap(desk.book.events.first{$0.id==answer.item.entry})
        XCTAssertEqual(moved.version,2)
        XCTAssertEqual(moved.segments.first?.value.start.day,plan.day)
        XCTAssertEqual(desk.book.events.filter{$0.version==1}.count,2)
        XCTAssertEqual(desk.account?.library?.activity.first{$0.id==moved.last}?.calendar,moved.id)
        await desk.signOut()
    }
    @MainActor func testPhoneOpensActivityAndUndoesMove() async throws {
        let desk=Desk(files:files,vault:vault)
        try await enter(desk)
        let event=try XCTUnwrap(desk.account?.library?.activity.first{$0.calendar != nil})
        let s=try XCTUnwrap(desk.book.events.first{$0.id==event.calendar})
        XCTAssertEqual(event.calendarIndex,0)
        XCTAssertEqual(event.calendarVersion,s.version);XCTAssertEqual(event.id,s.last)
        XCTAssertEqual(s.segments.first?.value.title,"Methods")
        XCTAssertEqual(desk.book.events.first{$0.segments.first?.value.title=="Presentation"}?.version,1)
        await desk.undoCalendar(s)
        let original=try XCTUnwrap(desk.book.events.first{$0.id==s.id})
        XCTAssertEqual(original.version,3)
        XCTAssertEqual(original.segments.first?.value.start.day,Calendar.agenda(.current).dayKey(Date()))
        XCTAssertEqual(desk.book.current?.revision,1)
        await desk.signOut()
    }

    @MainActor func testSavePersonalCopyOnPhone()async throws {
        let desk=Desk(files:files,vault:vault)
        desk.edit(title:"Reeds",text:original)
        try await enter(desk,copy:true)
        await desk.save()
        desk.edit(text:second)
        await desk.save()
        let project=try XCTUnwrap(desk.book.current?.space)
        let info=try await desk.accountDetails()
        XCTAssertFalse(info.requiresSignIn)
        let signed=desk.session
        let s=PersonalSelection(projects:[project],history:true)
        var observed:[Double]=[]
        let result=try await desk.makePersonalCopy(s,reviewed:info){observed.append($0)}
        XCTAssertEqual(result.receipt.notes,1)
        XCTAssertEqual(result.receipt.versions,2)
        XCTAssertEqual(result.receipt.projects,1)
        XCTAssertEqual(result.receipt.recordings,0)
        let contents=try XCTUnwrap(result.receipt.inventory)
        XCTAssertEqual(contents.projects.map(\.id),[project])
        XCTAssertEqual(contents.projects.first?.counts.versions,2)
        XCTAssertEqual(contents.projects.first?.counts.latestNote,desk.book.current?.updatedAt)
        XCTAssertTrue(contents.includes.history)
        XCTAssertFalse(contents.includes.audio)
        XCTAssertEqual(try files.read(signed).text,second)
        let stable=try XCTUnwrap(desk.account)
        XCTAssertTrue(try XCTUnwrap(LocalWork(desk.book,owner:stable.owner,device:stable.device,selection:s)).empty)
        desk.edit(text:"Local unsubmitted change")
        let status=try XCTUnwrap(LocalWork(desk.book,owner:stable.owner,device:stable.device,selection:s))
        XCTAssertEqual(status.pending,0)
        let item=try XCTUnwrap(status.items.first)
        XCTAssertEqual(item.kind,.note)
        XCTAssertEqual(status.items.count,1)
        desk.panel = .account
        XCTAssertTrue(desk.reviewLocal(item,from:status))
        XCTAssertNil(desk.panel)
        XCTAssertEqual(desk.book.text,"Local unsubmitted change")
        XCTAssertEqual(desk.book.current?.textBlock()?.text,second)
        XCTAssertEqual(try files.read(signed).text,"Local unsubmitted change")
        XCTAssertTrue(desk.book.activeChanges.isEmpty)
        XCTAssertEqual(observed.last,1)
        XCTAssertEqual(result.receipt.digest,result.bytes.sha256)
        XCTAssertEqual(desk.session,signed)
        XCTAssertEqual(try files.read(signed).current?.textBlock()?.text,second)
        XCTAssertEqual(try files.read(nil).text,original)
        let destination=folder.appending(path:"Personal.zip")
        try result.bytes.write(to:destination,options:.atomic)
        XCTAssertEqual(try Data(contentsOf:destination).sha256,result.receipt.digest)
        await desk.signOut()
    }

    @MainActor func testVerifySameAccountForTabletExport()async throws {
        let desk=Desk(files:files,vault:vault)
        try await enter(desk)
        let signed=desk.session,project=try XCTUnwrap(desk.book.current?.space)
        var info=try await desk.accountDetails()
        // Exercise the extra verification branch without waiting five minutes.
        info.verifiedUntil=0
        let result=try await desk.makePersonalCopy(.init(projects:[project]),reviewed:info)
        XCTAssertEqual(result.receipt.versions,1)
        XCTAssertEqual(result.receipt.notes,1)
        let contents=try XCTUnwrap(result.receipt.inventory)
        XCTAssertFalse(contents.includes.history)
        XCTAssertEqual(contents.projects.first?.id,project)
        XCTAssertEqual(contents.projects.first?.counts.versions,1)
        XCTAssertEqual(contents.projects.first?.counts.latestNote,desk.book.current?.updatedAt)
        XCTAssertEqual(result.bytes.sha256,result.receipt.digest)
        XCTAssertEqual(signed,desk.session)
        XCTAssertEqual(desk.book.text,second)
        let again=try await desk.accountDetails()
        XCTAssertEqual(again.device,info.device)
        XCTAssertEqual(again.devices.map(\.id).sorted(),info.devices.map(\.id).sorted())
        let profile=try await desk.makePersonalCopy(.init(),reviewed:again)
        XCTAssertEqual(profile.receipt.projects,0)
        XCTAssertEqual(profile.receipt.notes,0)
        XCTAssertTrue(try XCTUnwrap(profile.receipt.inventory).projects.isEmpty)
        do {
            _=try await desk.accountRequest(AccountAction(kind:"copyBytes",owner:again.owner,copy:profile.receipt.id,offset:0))
            XCTFail("Temporary archive was retained")
        }catch CarryIssue.service("copy_stale",_){}
        await desk.signOut()
    }

    // Timings include real device storage and API calls. This isolates the
    // editor model, not launch animation, keyboard latency or live Fly wake.
    private var samples:[String:[Double]]=[:]
    private func clock()->TimeInterval {ProcessInfo.processInfo.systemUptime}
    private func add(_ name:String,_ start:TimeInterval){samples[name,default:[]].append(1000*(clock()-start))}
    private func log(_ message:String){
        FileHandle.standardError.write(Data(("CARRY_SAMPLE "+message+"\n").utf8))
    }
    private func report(_ name:String)throws {
        let values=try XCTUnwrap(samples[name]?.sorted())
        XCTAssertEqual(values.count,30)
        guard values.count==30 else {return}
        let p50=(values[14]+values[15])/2
        let row=[p50,values[28],values[29]].map{String(format:"%.3f",locale:Locale(identifier:"en_US_POSIX"),$0)}
        log(name+" 30 "+row.joined(separator:" "))
    }

    // The service and both simulators use the host's clock. Compare receipt
    // latency on a monotonic clock and peer arrival against the service's
    // version timestamp. Neither measurement includes SwiftUI rendering.
    @MainActor func testTwoDeviceLatency() async throws {
        let desk=Desk(files:files,vault:vault)
        try await enter(desk)
        let first=try XCTUnwrap(desk.account?.notes.first),session=try XCTUnwrap(desk.session)
        XCTAssertEqual(first.revision,1)
        desk.select(first.id)
        func reading(_ revision:Int)->String {
            "Reading \(revision) ".padding(toLength:2000,withPad:"x",startingAt:0)
        }
        let mark=Selection(start:3,length:2)
        desk.remember(mark,of:first.id)
        for revision in 2...61 {
            XCTAssertEqual(desk.book.current?.revision,revision-1)
            XCTAssertEqual(desk.book.text,reading(revision-1))
            let author=revision.isMultiple(of:2) ? "iPhone":"iPad"
            if desk.label==author {
                desk.edit(text:reading(revision))
                XCTAssertTrue(desk.stored)
                let sent=clock()
                await desk.save()
                add("ack",sent)
            } else {
                // A device joining can trigger its own account update.
                let deadline=clock()+20
                while desk.book.current?.revision==revision-1 && clock()<deadline {
                    if await desk.waitForChanges(){await desk.refresh(quiet:true)}
                    XCTAssertFalse(desk.offline || desk.locked)
                }
                let note=try XCTUnwrap(desk.book.current)
                let delay=Date().alertMS-note.updatedAt
                XCTAssertGreaterThanOrEqual(delay,0)
                samples["peer",default:[]].append(Double(delay))
            }
            XCTAssertEqual(desk.book.selected,first.id)
            XCTAssertEqual(desk.book.current?.revision,revision)
            XCTAssertEqual(desk.book.text,reading(revision))
            XCTAssertEqual(desk.book.selection,mark)
            XCTAssertEqual(desk.book.current?.updatedBy,author)
            XCTAssertNil(desk.book.local)
            XCTAssertTrue(desk.stored)
            XCTAssertTrue(desk.account?.reviews.isEmpty==true)
        }
        XCTAssertEqual(try files.read(session).current?.revision,61)
        try report("ack")
        try report("peer")
    }

    @MainActor func testLargeWorkspaceOnDevice() async throws {
        let desk=Desk(files:files,vault:vault)
        try await enter(desk)
        let current=try XCTUnwrap(desk.account),session=try XCTUnwrap(desk.session)
        XCTAssertEqual(current.spaces.count,10)
        XCTAssertEqual(current.notes.count,1000)
        XCTAssertEqual(current.library?.files?.count,100)
        XCTAssertEqual(current.spaces.reduce(0){$0+$1.details.tasks.count},10000)
        let target=try XCTUnwrap(current.notes.max(by:{$0.revision<$1.revision}))
        let baseline=desk.label=="iPhone" ? 100:130
        XCTAssertEqual(target.revision,baseline)
        desk.select(target.id)
        let firstText=desk.book.text
        func bytes()throws ->Int {
            try FileManager.default.contentsOfDirectory(at:folder,includingPropertiesForKeys:[.fileSizeKey,.isRegularFileKey])
                .reduce(0){partial,url in
                    let values=try url.resourceValues(forKeys:[.fileSizeKey,.isRegularFileKey])
                    return partial+(values.isRegularFile==true ? values.fileSize ?? 0:0)
                }
        }
        let before=try bytes()
        for _ in 0..<30 {
            let start=clock()
            let value=try files.read(session)
            add("read",start)
            XCTAssertEqual(value.current?.revision,baseline)
            XCTAssertEqual(value.text,firstText)
        }
        try report("read")
        let ready=try DeviceSearch(desk.book)
        for i in 0..<30 {
            let start=clock()
            let result=try ready.find(.init(query:"Read \(i) section 7",kind:.all))
            add("search",start)
            XCTAssertEqual(result.hits.count,10)
            XCTAssertTrue(result.hits.allSatisfy{$0.kind == .tasks})
        }
        try report("search")
        for _ in 0..<30 {
            let start=clock()
            let lookup=try DeviceSearch(desk.book)
            add("index",start)
            XCTAssertFalse(try lookup.find(.init(kind:.projects)).hits.isEmpty)
        }
        try report("index")
        for n in 1...30 {
            let select=clock()
            desk.select(target.id)
            add("reactivate",select)
            XCTAssertTrue(desk.stored && desk.book.canEdit)
            let line=String(firstText.prefix(1980))+" · Reading \(n)"
            let edit=clock()
            desk.edit(text:line)
            add("edit",edit)
            XCTAssertTrue(desk.stored)
            XCTAssertEqual(desk.book.text,line)
            let send=clock()
            await desk.save()
            add("save",send)
            XCTAssertEqual(desk.book.current?.revision,baseline+n)
            XCTAssertNil(desk.book.local)
            XCTAssertEqual(desk.book.text,line)
        }
        for name in ["reactivate","edit","save"] {try report(name)}
        let persisted=try files.read(session)
        XCTAssertEqual(persisted.current?.revision,baseline+30)
        XCTAssertEqual(persisted.account?.notes.count,1000)
        XCTAssertEqual(persisted.text,desk.book.text)
        log("bytes \(before) \(try bytes())")
        await desk.signOut()
    }

    @MainActor func testSupportReceiptAfterServiceInterruption() async throws {
        let desk=Desk(files:files,vault:vault)
        desk.edit(title:"Confidential filename.m4a",text:original)
        try await enter(desk,copy:true)
        let access=try XCTUnwrap(desk.session)
        await desk.save()
        let queued=try XCTUnwrap(desk.book.local?.pending)
        XCTAssertEqual(try files.read(access).local?.pending,queued)
        XCTAssertTrue(desk.offline)
        let scope=desk.helpScope
        XCTAssertEqual(scope,.workspace(access.fileKey))
        do {_=try await ServiceStatus.check();XCTFail("The disconnected check was accepted.")}
        catch {XCTAssertTrue(error is URLError)}
        XCTAssertEqual(desk.book.local?.pending,queued)
        let details=desk.supportDetails()
        XCTAssertEqual(desk.syncHelp?.groups.map(\.problem),[.connection])
        XCTAssertTrue(details.contains("Waiting after connection: 1"))
        for secret in [original,queued.title,queued.operation,access.token,access.owner,access.fileKey] {
            XCTAssertFalse(details.contains(secret))
        }
        let report=try XCTUnwrap(SupportMessage(topic:.problem,text:"One save is still waiting.",diagnostics:details))
        let record=HelpReference()
        do {
            _=try await desk.requestHelp(record,scope:scope,message:report)
            XCTFail("The first receipt was withheld.")
        } catch {XCTAssertTrue(error is URLError)}
        let again=Desk(files:files,vault:vault)
        XCTAssertEqual(again.book.local?.pending,queued)
        XCTAssertEqual(again.syncHelp?.groups.map(\.problem),[.connection])
        let saved=try XCTUnwrap(files.references(again.helpScope).first)
        XCTAssertTrue(saved.id==record.id)
        XCTAssertFalse(saved.confirmed)
        let response=try await again.requestHelp(saved,scope:scope)
        XCTAssertEqual(response.response,"Reconnect and retry your waiting change.")
        XCTAssertTrue(try files.references(scope).first?.confirmed==true)
        let status=try await ServiceStatus.check()
        XCTAssertEqual(status.state,.reachable)
        for _ in 0..<30 where again.book.local?.pending != nil {
            try await Task.sleep(for:.milliseconds(200))
            await again.refresh(quiet:true)
        }
        XCTAssertNil(again.book.local?.pending)
        XCTAssertEqual(again.book.current?.revision,1)
        XCTAssertEqual(again.book.text,original)
        XCTAssertEqual(again.syncHelp?.waiting,0)
        XCTAssertFalse(again.supportDetails().contains("Waiting after"))
        await again.signOut()
        XCTAssertNil(again.syncHelp)
        XCTAssertEqual(again.helpScope,.locked)
        XCTAssertTrue(try files.references(.locked).isEmpty)
        XCTAssertFalse(again.supportDetails().contains("sync"))
        do {
            _=try await again.requestHelp(saved,scope:scope)
            XCTFail("Old workspace support was still open.")
        } catch CarryIssue.wrongAccount {}
    }

    @MainActor func testSupportStaysPrivateAndTheNoteArrives() async throws {
        let desk=Desk(files:files,vault:vault)
        try await enter(desk)
        XCTAssertEqual(desk.book.text,original)
        XCTAssertEqual(desk.book.current?.revision,1)
        XCTAssertTrue(try files.references(desk.helpScope).isEmpty)
        XCTAssertTrue(desk.supportDetails().contains("iPadOS"))
        await desk.signOut()
    }

    @MainActor func testSetRegionDuringDraft() async throws {
        let desk=Desk(files:files,vault:vault)
        desk.edit(title:"Reeds",text:original)
        try await enter(desk,copy:true)
        await desk.save()
        XCTAssertEqual(desk.book.current?.revision,1)
        let unsent="À midi · نهر ١٢ · 12,45 USD"
        desk.edit(text:unsent)
        let note=try XCTUnwrap(desk.book.selected)
        let selection=Selection(start:2,length:4)
        desk.remember(selection,of:note)
        let write=try XCTUnwrap(desk.book.local?.write)
        let info=try await desk.accountDetails()
        var region=info.profile
        region.language="fr";region.systemLanguage=false;region.zone="Europe/Paris"
        region.dateFormat="long";region.clock="h23";region.weekStarts="Sunday"
        region.transcription="es";region.responseLanguage="ar";region.displayName="Léa"
        XCTAssertTrue(info.supportsReplies)
        try await desk.saveRegion(region,owner:info.owner,version:info.version)
        let again=Desk(files:files,vault:vault)
        XCTAssertEqual(again.book.region,region)
        XCTAssertEqual(again.book.region.replies.language,"ar")
        XCTAssertEqual(again.book.selected,note)
        XCTAssertEqual(again.book.selections[note],selection)
        XCTAssertEqual(again.book.local?.write,write)
        XCTAssertEqual(again.book.text,unsent)
        XCTAssertEqual(again.book.current?.revision,1)
        XCTAssertEqual(AgendaSelection(again.book).zone.identifier,"Europe/Paris")
        XCTAssertEqual(RegionalNumber.canonical("12,45",locale:again.book.region.locale),"12.45")
    }

    @MainActor func testTabletReceivesRegionAndProtectsStaleEdit() async throws {
        let desk=Desk(files:files,vault:vault)
        try await enter(desk)
        XCTAssertEqual(desk.book.text,original)
        XCTAssertEqual(desk.account?.name,"Léa")
        XCTAssertEqual(desk.book.region.language,"fr")
        XCTAssertEqual(desk.book.region.replies.language,"ar")
        XCTAssertEqual(desk.book.region.transcription,"es")
        XCTAssertEqual(AgendaSelection(desk.book).calendar.firstWeekday,1)
        let info=try await desk.accountDetails()
        XCTAssertEqual(info.version,1)
        var next=info.profile
        next.language="ar";next.responseLanguage="fr";next.zone="Asia/Riyadh";next.weekStarts="Saturday";next.clock="h12"
        try await desk.saveRegion(next,owner:info.owner,version:info.version)
        do {
            try await desk.saveRegion(info.profile,owner:info.owner,version:info.version)
            XCTFail("A stale client replaced newer choices.")
        } catch CarryIssue.service("changed",_) {}
        let restored=Desk(files:files,vault:vault)
        XCTAssertEqual(restored.book.region,next)
        XCTAssertEqual(restored.book.region.direction,.rightToLeft)
        XCTAssertEqual(restored.book.text,original)
    }

    @MainActor func testPhoneReceivesRightToLeftRegion() async throws {
        let desk=Desk(files:files,vault:vault)
        try await enter(desk)
        XCTAssertEqual(desk.book.text,original)
        XCTAssertEqual(desk.book.region.language,"ar")
        XCTAssertEqual(desk.book.region.replies.language,"fr")
        XCTAssertEqual(desk.book.region.direction,.rightToLeft)
        XCTAssertEqual(desk.book.region.transcription,"es")
        let calendar=AgendaSelection(desk.book).calendar
        XCTAssertEqual(calendar.firstWeekday,7)
        XCTAssertEqual(calendar.timeZone.identifier,"Asia/Riyadh")
    }

    @MainActor func testSecondAccountHasNoWorkspaceData() async throws {
        let desk=Desk(files:files,vault:vault)
        try await enter(desk)
        XCTAssertNil(desk.account?.library?.profile)
        XCTAssertEqual(desk.account?.notes.count,0)
        XCTAssertTrue(desk.book.drafts.isEmpty)
        XCTAssertTrue(desk.book.events.isEmpty)
        XCTAssertTrue(desk.book.focusHistory.isEmpty)
        XCTAssertTrue(desk.book.spare.runs.isEmpty)
        XCTAssertTrue(desk.book.spare.pending.isEmpty)
        XCTAssertTrue(desk.decisions.isEmpty)
        XCTAssertTrue(desk.account?.library?.captures?.isEmpty ?? true)
        XCTAssertTrue(desk.book.alerts.schedules.isEmpty)
        XCTAssertTrue(desk.book.alerts.marks.isEmpty)
        XCTAssertTrue(desk.book.tools.isEmpty)
        XCTAssertTrue(desk.book.toolQueue.isEmpty)
        XCTAssertTrue(desk.book.paperShelf.pages.isEmpty)
        XCTAssertTrue(desk.book.paperShelf.scans.isEmpty)
        XCTAssertTrue(desk.book.text.isEmpty)
        await desk.signOut()
    }
}

extension XCTestCase {
    @MainActor func settleAlerts(_ desk:Desk) async throws {
        let end=Date().addingTimeInterval(10)
        while (desk.busy || !desk.book.alertJournal.queue.isEmpty) && Date()<end {
            if desk.book.alertJournal.queue.contains(where:{$0.problem != nil}) {break}
            try await Task.sleep(for:.milliseconds(100))
            if !desk.busy {await desk.refresh(quiet:true)}
        }
        XCTAssertTrue(desk.book.alertJournal.queue.isEmpty)
    }
    @MainActor func setPhoneNotificationRoutes(_ desk:Desk,files:DeviceStore) async throws {
        await desk.save()
        let account=try XCTUnwrap(desk.account)
        let note=try XCTUnwrap(desk.book.current)
        XCTAssertEqual(note.revision,1)
        let tomorrow=Calendar.civil.move(Calendar.civil.dayKey(Date()),by:1)!
        let preferences=AlertPreferences(modes:["question":.digest,"job":.inbox],devices:[account.device],
                                          quiet:[QuietPeriod(day:5)],zone:"UTC",muted:[note.space])
        let revision=AlertPreferenceRevision(desk.book)
        XCTAssertEqual(revision.version,0)
        let review=try XCTUnwrap(AlertPreferenceReview(preferences,from:revision,in:desk.book))
        XCTAssertEqual(review.route(.job,space:note.space).mode,.muted)
        XCTAssertEqual(review.route(.question).mode,.digest)
        XCTAssertTrue(desk.book.alertJournal.queue.isEmpty)
        let change=try XCTUnwrap(revision.change(preferences,in:desk.book))
        XCTAssertTrue(desk.alertChange(change))
        XCTAssertNil(revision.change(preferences,in:desk.book))
        let wake=AlertSpec(kind:.wake,title:"Field alarm",day:tomorrow,weekdays:Array(1...7),count:5,
                           devices:[account.device],alarm:true,overrideQuiet:true)
        XCTAssertTrue(desk.alertChange(.init(kind:.schedule,base:0,id:newID(),spec:wake,future:false)))
        try await settleAlerts(desk)
        let source:Value = .object(["note":.string(note.id),"revision":.int(1)])
        let call:SectionBlock=["kind":.string("prepare"),"proposal":.object(["source":source,"summary":.string("Check river map"),
            "effect":.object(["kind":.string("warning"),"target":source,"detail":.string("Compare map")])])]
        let ok=await desk.decide(note.space,call)
        XCTAssertTrue(ok)
        XCTAssertEqual(desk.book.alerts.schedules.count,1)
        XCTAssertTrue(desk.book.alerts.windows.isEmpty)
        XCTAssertTrue(try files.read(desk.session).alertJournal.queue.isEmpty)
    }
    @MainActor func checkRevisedWake(_ desk:Desk,restored:Bool) throws ->AlertOccurrence {
        let plan=AlertPlan(desk.book)
        let first=try XCTUnwrap(plan.events.first{$0.message?.source=="decision"})
        XCTAssertTrue(first.archived)
        XCTAssertFalse(first.read)
        XCTAssertEqual(first.mark?.history.map(\.action),["dismiss","archive"])
        XCTAssertEqual(plan.events.filter{$0.family == .wake && !$0.ended}.count,4)
        let mornings=plan.events.filter{$0.family == .wake}
        let schedule=try XCTUnwrap(desk.book.alerts.schedules.first)
        XCTAssertEqual(mornings.map(\.ref.version),[1,2,1,3,3])
        XCTAssertEqual(mornings.compactMap{$0.ref.scheduleDay.flatMap{schedule.spec(on:$0)?.minute}},[390,490,390,475,475])
        XCTAssertEqual(mornings.first?.mark?.history.map(\.action),["skip"])
        XCTAssertEqual(mornings.dropFirst().first?.title,"Meet the group")
        let selected=try XCTUnwrap(schedule.segments.first?.devices.first)
        XCTAssertTrue(mornings.allSatisfy{$0.devices==[selected]})
        if restored {
            XCTAssertEqual(selected,plan.device)
            XCTAssertTrue(mornings.allSatisfy{$0.scope(plan.device)})
        } else {
            XCTAssertNotEqual(selected,plan.device)
            XCTAssertFalse(mornings.contains{$0.scope(plan.device)})
        }
        XCTAssertEqual(schedule.exceptions?.count,1)
        return first
    }
    @MainActor func waitForCalendar(_ desk:Desk) async throws {
        let deadline=Date().addingTimeInterval(8)
        while (desk.busy || !desk.book.agenda.queue.isEmpty) && Date()<deadline {
            if desk.book.agenda.queue.contains(where:{$0.problem != nil}) {break}
            try await Task.sleep(for:.milliseconds(60))
        }
        XCTAssertTrue(desk.book.agenda.queue.isEmpty,"Check queued calendar changes.")
        XCTAssertTrue(desk.stored)
    }
}

extension XCTestCase {
    // Two generated silent clips exercise actual M4A decoding and storage.
    // These are not microphone or speech recognition evidence.
    func quietTake(in inbox:DeviceInbox,frames:AVAudioFrameCount)throws->String {
        try inbox.prepare()
        let key=newID(),url=inbox.folder.appending(path:key+".m4a")
        do {
            let file=try AVAudioFile(forWriting:url,settings:[AVFormatIDKey:Int(kAudioFormatMPEG4AAC),
                AVSampleRateKey:44100,AVNumberOfChannelsKey:1,AVEncoderBitRateKey:64000])
            let pcm=try XCTUnwrap(AVAudioPCMBuffer(pcmFormat:file.processingFormat,frameCapacity:frames))
            pcm.frameLength=frames
            pcm.floatChannelData?[0].initialize(repeating:0,count:Int(frames))
            try file.write(from:pcm)
        }
        XCTAssertEqual(inbox.shortRecording(key),url)
        let clip=try AVAudioPlayer(contentsOf:url)
        XCTAssertGreaterThan(clip.duration,0)
        return key
    }
}
