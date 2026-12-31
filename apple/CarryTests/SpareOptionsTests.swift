import XCTest
@testable import Carry

extension SpareTests {
    func testStaleListCannotOpenAReplacementOrBorrowANewerParagraph() throws {
        var book=Notebook(account:account())
        let first=work(.explanation,120),other=work(.headline,60)
        book.spare.items=[first]
        let request=ShortRequest(selected:[space])
        let shown=ShortPlan(request,book:book)
        book.spare.items=[other]
        XCTAssertThrowsError(try book.planShortWork(request,expected:shown.selected))
        XCTAssertNil(book.spare.active)
        let a=account()
        let mismatch=Note(id:noteID,space:space,title:"Findings",blocks:[
            ["kind":.string("text"),"id":.string(block),"text":.string("Unrelated wording.")]],
            revision:1,updatedAt:1,updatedBy:"iPhone",device:device)
        XCTAssertNil(ShortItem(account:a,note:mismatch,block:block,format:.explanation,prompt:"Where?",seconds:60))
        try book.planShortWork(request,expected:[other],at:at)
        book.spare.runs[0].pause(at.addingTimeInterval(20))
        try book.spare.runs[0].shorten(to:120,at:at.addingTimeInterval(55))
        XCTAssertTrue(book.spare.active?.paused==true)
        XCTAssertEqual(book.spare.active?.remaining(at.addingTimeInterval(90)),120)
        XCTAssertThrowsError(try book.spare.runs[0].shorten(to:180))
    }
    func testShorterBudgetOffersOnlyFeasibleRemainingItemsAndKeepsTheAnswer() throws {
        var book=Notebook(account:account())
        var first=work(.explanation,180,"Why exclude blanks?")
        first.question=["id":.string(newID()),"message":.string(newID()),"version":.int(1)]
        let choose=work(.headline,90),record=work(.explanation,60,"How many?"),slow=work(.exercise,90)
        book.spare.items=[first,record,choose,slow]
        try book.planShortWork(.init(minutes:7,selected:[space]),at:at)
        var run=try XCTUnwrap(book.spare.active)
        XCTAssertEqual(run.turns[0].id,first.id)
        run.turns[0].response="No counts for blank rows"
        run.turns[0].recording=newID()
        try run.shorten(to:120,at:at.addingTimeInterval(24))
        XCTAssertEqual(run.remaining(at.addingTimeInterval(25)),119)
        run.request.input = .voice
        book.spare.runs[0]=run
        let offers=run.alternatives(in:book,offline:true,at:at.addingTimeInterval(26))
        XCTAssertEqual(offers.map(\.id),[record.id])
        let offer=try XCTUnwrap(offers.first)
        book.spare.items.append(work(.explanation,30))
        XCTAssertThrowsError(try book.chooseShortWork(offer,offline:true,at:at.addingTimeInterval(85)))
        book.spare.runs[0].request.input = .type
        XCTAssertThrowsError(try book.chooseShortWork(offer,offline:true,at:at.addingTimeInterval(32)))
        let changed=try XCTUnwrap(book.spare.active)
        let quiet=changed.alternatives(in:book,offline:true,at:at.addingTimeInterval(32))
        XCTAssertEqual(Set(quiet.map(\.id)),[choose.id,slow.id,record.id])
        let choice=try XCTUnwrap(quiet.first{$0.id==choose.id})
        try book.chooseShortWork(choice,offline:true,at:at.addingTimeInterval(33))
        XCTAssertThrowsError(try book.chooseShortWork(choice,offline:true,at:at.addingTimeInterval(34)))
        let reopened=try JSONDecoder().decode(Notebook.self,from:JSONEncoder().encode(book))
        let later=try XCTUnwrap(reopened.spare.active)
        XCTAssertEqual(later.turns.count,4)
        XCTAssertEqual(later.turns.first?.id,choose.id)
        XCTAssertEqual(later.turns.last?.response,run.turns[0].response)
        XCTAssertEqual(later.turns.last?.recording,run.turns[0].recording)
        XCTAssertEqual(later.spent,33)
        XCTAssertEqual(later.remaining(at.addingTimeInterval(37)),107)
        XCTAssertTrue(later.turns.allSatisfy{$0.result == .ready})
        XCTAssertTrue(reopened.spare.pending.isEmpty)
    }

    func testFileChangesBlockAStaleSwitchAndKeepTheOriginalSource() throws {
        var a=account()
        let file=newID()
        let meta=FileInfo(file:file,space:space,name:"Counts.csv",revision:"one",mime:"text/csv",digest:"reading",
                          provider:"local",kind:"csv",searchable:"yes",bytes:10,capturedAt:1,preview:true)
        let ref=Claim(claim:newID(),note:noteID,space:space,state:"valid",reason:"",atSave:"one",
                      source:["revision":.string("one"),"file":.string(file)],block:block,current:"one",
                      fileName:meta.name,beforeDigest:meta.digest,before:.init(value:"40",where:"Row 3"))
        a.library=ProjectLibrary(files:[meta],claims:[ref],closed:[],activity:[])
        var book=Notebook(account:a)
        let check=try XCTUnwrap(ShortItem(account:a,note:a.notes[0],block:block,format:.citation,prompt:"Count?",seconds:120,claim:ref))
        book.spare.items=[work(.card,60),check]
        try book.planShortWork(.init(selected:[space]),at:at)
        let run=try XCTUnwrap(book.spare.active)
        let offer=try XCTUnwrap(run.alternatives(in:book,offline:false,at:at).first)
        XCTAssertTrue(run.alternatives(in:book,offline:true,at:at).isEmpty)
        XCTAssertThrowsError(try book.chooseShortWork(offer,offline:true,at:at))
        book.account?.library?.files=[]
        XCTAssertThrowsError(try book.chooseShortWork(offer,offline:false,at:at))
        book.account?.library?.files=[meta]
        try book.chooseShortWork(offer,offline:false,at:at.addingTimeInterval(8))
        book.spare.runs[0].turns[0].response="Confirmed forty"
        book.account?.library?.claims?[0].current="two"
        XCTAssertNotNil(check.problem(in:book,offline:false))
        XCTAssertEqual(check.sourceClaim(in:book)?.current,"two")
        XCTAssertEqual(check.citedDigest,"reading")
        try book.submitShortWork(check.id,at:at.addingTimeInterval(12))
        let answer=try XCTUnwrap(book.spare.pending.first?.command["proposal"]?.object["answer"]?.object)
        XCTAssertEqual(answer["evidence"]?.object["revision"],.string("one"))
        XCTAssertEqual(answer["response"],.string("Confirmed forty"))
        book.account?.library?.claims?[0].block=newID()
        XCTAssertNil(check.sourceClaim(in:book))
        XCTAssertTrue(book.validDrafts)
    }

    func testSavedAttemptRestartsOnlyThatPassageAndNeverAutoSharesAudio() throws {
        var book=Notebook(account:account())
        let answer=work(.explanation,90),task=work(.headline,120)
        book.spare.items=[task,answer]
        try book.planShortWork(.init(minutes:7,selected:[space]),at:at)
        let run=try XCTUnwrap(book.spare.active)
        let clip=newID()
        book.spare.runs[0].turns[0].recording=clip
        book.spare.runs[0].turns[0].response="Original words"
        book.spare.runs[0].turns[0].rewrite="Edited reading"
        book.spare.runs[0].complete(.skipped,at:at.addingTimeInterval(17))
        XCTAssertNil(book.savedShortDraft(session:run.id,item:answer.id))
        book.spare.runs[0].complete(.skipped,at:at.addingTimeInterval(22))
        let draft=try XCTUnwrap(book.savedShortDraft(session:run.id,item:answer.id))
        var different=book
        different.account=Account(version:1,owner:owner,name:"Reader",device:newID(),identity:"development",cursor:"new",
            devices:[],spaces:book.account!.spaces,notes:book.account!.notes,reviews:[],worker:Worker(status:"disabled",checkedAt:nil))
        XCTAssertThrowsError(try different.resumeShortDraft(draft))
        different.account=nil
        XCTAssertNil(different.savedShortDraft(session:run.id,item:answer.id))
        try book.accept(account(2))
        // A changed revision excludes this item from a new queue. Returning
        // explicitly keeps the contribution tied to the old passage.
        XCTAssertTrue(ShortPlan(run.request,book:book).selected.isEmpty)
        try book.resumeShortDraft(draft,at:at.addingTimeInterval(60))
        XCTAssertThrowsError(try book.resumeShortDraft(draft))
        let active=try XCTUnwrap(book.spare.active)
        XCTAssertEqual(active.request.minutes,2)
        XCTAssertEqual(active.turns.count,1)
        XCTAssertEqual(active.turns[0].recording,clip)
        XCTAssertEqual(active.turns[0].response,"Original words")
        XCTAssertEqual(active.turns[0].rewrite,"Edited reading")
        XCTAssertEqual(active.turns[0].item.revision,1)
        XCTAssertEqual(active.spent,0)
        XCTAssertEqual(book.spare.runs[1].spent,22)
        XCTAssertEqual(book.spare.runs[1].turns[0].result,.skipped)
        try book.submitShortWork(answer.id,at:at.addingTimeInterval(72))
        let submission=try XCTUnwrap(book.spare.pending.first)
        XCTAssertNil(submission.clip)
        XCTAssertTrue(book.clips.isEmpty)
        let proposal=try XCTUnwrap(submission.command["proposal"]?.object)
        XCTAssertEqual(proposal["source"]?.object["revision"],.int(1))
        XCTAssertEqual(proposal["answer"]?.object["seconds"],.int(12))
        XCTAssertNil(book.savedShortDraft(session:run.id,item:answer.id))
        XCTAssertThrowsError(try book.resumeShortDraft(draft))
        XCTAssertEqual(book.spare.pending.count,1)
        XCTAssertNil(book.spare.active)
    }
}
