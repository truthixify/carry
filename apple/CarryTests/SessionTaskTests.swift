import XCTest
@testable import Carry

extension LastBarTests {
    func testPreparationTimeCannotTurnIntoImmediateWorkWhenTheFormIsLeftOpen() {
        let now=Date(timeIntervalSince1970:1_800_000_000)
        let selected=now.addingTimeInterval(60)
        var policy=PreparationPolicy(enabled:true,version:1,mode:"workspace",
            until:now.addingTimeInterval(120).alertMS,jobs:[])
        XCTAssertEqual(policy.timing(for:nil,now:now),.ready(0))
        XCTAssertEqual(policy.timing(for:selected,now:now),.ready(selected.alertMS))
        XCTAssertEqual(policy.timing(for:selected,now:selected),.passed)
        XCTAssertFalse(policy.timing(for:selected,now:selected.addingTimeInterval(1)).canSend)
        XCTAssertEqual(policy.timing(for:now.addingTimeInterval(120),now:now),.outsideWindow)
        XCTAssertEqual(policy.timing(for:nil,now:now.addingTimeInterval(120)),.unavailable)
        policy.until=now.addingTimeInterval(31*86400).alertMS
        XCTAssertTrue(policy.timing(for:now.addingTimeInterval(30*86400),now:now).canSend)
        XCTAssertEqual(policy.timing(for:now.addingTimeInterval(30*86400+1),now:now),.outsideWindow)
        policy.until=nil
        XCTAssertFalse(policy.timing(for:nil,now:now).canSend)
    }

    func testBoxConfirmationRequiresACommittedReadOfThatVersion() {
        let spot=SourceSpot(file:newID(),revision:"102",part:0,start:0,end:4)
        func receipt(_ provider:String="box",mode:String="workspace",state:String="review",
                     reads:Int=1,version:String="102",ended:Int64=6,attempt:String="committed")->Preparation {
            let read=Preparation.Attempt(id:newID(),state:attempt,started:3,ended:ended,contact:4,
                checkpointAt:5,reads:reads,ceilingCents:5,inputBytes:9,outputBytes:4,storageBytes:13,renewals:0)
            return Preparation(id:newID(),space:space,file:spot.file,revision:version,provider:provider,
                mode:mode,outcome:"Check the reading",zone:"UTC",state:state,progress:"",requestedBy:"iPad",
                scheduledAt:1,runAt:2,expires:20,completedAt:6,minutes:15,version:1,ceilingCents:5,
                attempts:[read],plan:keptPlan(spot).plan)
        }
        XCTAssertEqual(receipt().checkedBoxAt,6)
        XCTAssertNil(receipt("box-sample").checkedBoxAt)
        XCTAssertNil(receipt(mode:"simulation").checkedBoxAt)
        XCTAssertNil(receipt(state:"waiting").checkedBoxAt)
        XCTAssertNil(receipt(state:"blocked").checkedBoxAt)
        XCTAssertNil(receipt(reads:0).checkedBoxAt)
        XCTAssertNil(receipt(version:"101").checkedBoxAt)
        XCTAssertNil(receipt(ended:7).checkedBoxAt)
        XCTAssertNil(receipt(attempt:"prepared").checkedBoxAt)
    }

    private func assigned(_ account:Account,_ task:ProjectTask)->Account {
        Account(version:account.version,owner:account.owner,name:account.name,device:account.device,
            identity:account.identity,cursor:account.cursor,devices:account.devices,
            spaces:[Space(id:space,title:"Course",organization:Organization(tasks:[task]))],
            notes:account.notes,reviews:account.reviews,worker:account.worker,library:account.library,
            offlineUntil:account.offlineUntil)
    }

    private func keptPlan(_ source:SourceSpot,task:String?=nil)->Preparation {
        let plan=Preparation.Plan(steps:[.init(instruction:"Read the response",minutes:35)],
            source:source,reason:"Check the source",quote:"West",deadline:"2037-03-18")
        return Preparation(id:newID(),space:space,file:source.file,revision:source.revision,provider:"local",
            mode:"simulation",outcome:"Review responses",zone:"UTC",state:"finished",progress:"",requestedBy:"iPad",
            scheduledAt:1,runAt:1,expires:5,minutes:35,version:4,ceilingCents:5,attempts:[],plan:plan,choice:"keep",task:task)
    }

    func testKeptPlanRequiresCurrentProjectNoteAndServiceSupportForOneExplicitTask()throws {
        let file=source(Data("West".utf8))
        let spot=SourceSpot(file:file.file,revision:file.revision,part:0,start:0,end:4)
        let job=keptPlan(spot)
        var account=try XCTUnwrap(notebook([file]).account)
        account.library?.schedule=PreparationPolicy(enabled:false,version:7,jobs:[job])
        XCTAssertNil(job.taskRequest(in:account,note:note))
        account.library?.schedule?.taskCreation=true
        XCTAssertEqual(job.taskRequest(in:account,note:note),["kind":.string("makeTask"),"job":.string(job.id),
            "version":.int(job.version),"note":.string(note)])
        XCTAssertNil(job.taskRequest(in:account,note:nil)?["note"])
        XCTAssertNil(job.taskRequest(in:account,note:newID()))
        var dismissed=job
        dismissed.choice="dismiss"
        XCTAssertNil(dismissed.taskRequest(in:account,note:note))
        account.library?.schedule=PreparationPolicy(enabled:false,version:8,jobs:[],taskCreation:true)
        XCTAssertNil(job.taskRequest(in:account,note:note))
    }

    func testKeptScheduleUsesTaskIdentityMinutesAndSourceWithoutAcceptingSuggestedDeadline()throws {
        let file=source(Data("West".utf8))
        let spot=SourceSpot(file:file.file,revision:file.revision,part:0,start:0,end:4)
        let work=ProjectTask(title:"Check West",note:note,source:spot)
        let job=keptPlan(spot,task:work.id)
        var account=try XCTUnwrap(notebook([file]).account)
        account=assigned(account,work)
        account.library?.schedule=PreparationPolicy(enabled:true,version:7,jobs:[job],taskCreation:true,deadlineChoice:true)
        var draft=try XCTUnwrap(job.scheduledDraft(in:account,zone:.gmt))
        XCTAssertEqual(draft.value.goal,job.outcome)
        XCTAssertEqual(draft.value.title,work.title)
        XCTAssertEqual(draft.value.note,note)
        XCTAssertEqual(draft.value.minutes,35)
        XCTAssertEqual(draft.value.estimate,35)
        XCTAssertNil(draft.value.due)
        XCTAssertTrue(draft.value.reminders.isEmpty)
        XCTAssertEqual(draft.command.id,work.id)
        XCTAssertEqual(draft.command.existingTask?.source,spot)
        XCTAssertFalse(draft.canChangeProject)
        XCTAssertNil(draft.command.existingTask?.suggestion)
        draft.chooseSuggestedDate(true)
        XCTAssertEqual(draft.value.due,AgendaStamp(day:"2037-03-18",zone:"UTC"))
        XCTAssertEqual(draft.command.existingTask?.suggestion,SessionDateProof(job:job.id,version:job.version))
        draft.chooseSuggestedDate(false)
        XCTAssertNil(draft.value.due)
        XCTAssertNil(draft.command.existingTask?.suggestion)
        draft.value.due=AgendaStamp(day:"2037-03-10",zone:"UTC",minute:750)
        draft.chooseSuggestedDate(true)
        XCTAssertEqual(draft.value.due?.day,"2037-03-10")
        XCTAssertNil(draft.command.existingTask?.suggestion)
        XCTAssertNil(job.taskRequest(in:account,note:note))
        var changed=work
        changed.source=SourceSpot(file:file.file,revision:"102",part:1,start:0,end:4)
        account=assigned(account,changed)
        XCTAssertNil(job.scheduledDraft(in:account,zone:.gmt))
        var done=work;done.done=true
        account=assigned(account,done)
        XCTAssertNil(job.scheduledDraft(in:account,zone:.gmt))
    }

    func testTimerAndHistoryKeepOriginalPassageWhenTaskChangesWithoutCrossingProjects()throws {
        let file=source(Data("West".utf8))
        let spot=SourceSpot(file:file.file,revision:file.revision,part:0,start:0,end:4)
        let work=ProjectTask(title:"Check West",note:note,source:spot)
        let job=keptPlan(spot,task:work.id)
        var account=try XCTUnwrap(notebook([file]).account)
        account=assigned(account,work)
        let draft=try XCTUnwrap(job.scheduledDraft(in:account,zone:.gmt))
        let series=try draft.command.applying(to:nil,undo:nil,operation:newID(),now:Date())
        account.library?.calendar=[series]
        var book=Notebook(account:account)
        let item=try XCTUnwrap(series.occurrence(0,in:.gmt))
        XCTAssertEqual(book.focusSource(item),spot)
        var related=draft.value
        related.kind = .session;related.task=work.id
        let session=try AgendaCommand.set(related,space:space).applying(to:nil,undo:nil,operation:newID(),now:Date())
        XCTAssertEqual(book.focusSource(try XCTUnwrap(session.occurrence(0,in:.gmt))),spot)
        let wrong=try AgendaCommand.set(related,space:newID()).applying(to:nil,undo:nil,operation:newID(),now:Date())
        XCTAssertNil(book.focusSource(try XCTUnwrap(wrong.occurrence(0,in:.gmt))))
        var program=item.focusProgram
        program.mode = .custom;program.work=item.value.minutes
        let instant=FocusAnchor.now
        try book.controlFocus(.init(kind:.start,program:program),now:instant)
        XCTAssertEqual(book.timer?.source,spot)
        XCTAssertEqual(book.timer?.limit,35*60_000)
        book=try JSONDecoder().decode(Notebook.self,from:JSONEncoder().encode(book))
        var detached=work;detached.source=nil
        book.account=assigned(account,detached)
        XCTAssertNil(book.focusSource(item))
        XCTAssertEqual(book.timer?.source,spot)
        try book.controlFocus(.init(kind:.finish,progress:"Read",next:"Check"),now:instant)
        XCTAssertNil(book.timer)
        XCTAssertEqual(book.focusHistory.first?.source,spot)
        XCTAssertEqual(book.account?.spaces.first?.organization?.tasks.first?.done,false)
    }
}
