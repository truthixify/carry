import XCTest
@testable import Carry

final class SpareTests:XCTestCase {
    let space=newID(),owner=newID(),block=newID(),device=newID(),noteID=newID()
    let at=Date(timeIntervalSince1970:1_790_000_000)
    func account(_ revision:Int=1)->Account {
        let note=Note(id:noteID,space:space,title:"Findings",blocks:[
            ["kind":.string("text"),"id":.string(block),"text":.string("We counted forty responses.")]],
            revision:revision,updatedAt:1,updatedBy:"iPhone",device:device)
        return Account(version:1,owner:owner,name:"Reader",device:device,identity:"development",cursor:"c",
            devices:[],spaces:[Space(id:space,title:"River")],notes:[note],reviews:[],worker:Worker(status:"disabled",checkedAt:nil))
    }
    func work(_ format:ShortFormat,_ seconds:Int,_ prompt:String="Where?")->ShortItem {
        let a=account()
        return ShortItem(account:a,note:a.notes[0],block:block,format:format,prompt:prompt,seconds:seconds,
                         choices:["River","West bank"],expected:"West bank")!
    }
    func testSpeechOnlyBecomesQuietWithOriginalAndProposedTextSeparate() throws {
        var book=Notebook(account:account())
        let item=work(.explanation,240)
        book.spare.items=[item,work(.headline,60),work(.explanation,540)]
        let request=ShortRequest(minutes:7,input:.voice,selected:[space])
        let plan=ShortPlan(request,book:book)
        XCTAssertEqual(plan.selected.map(\.id),[item.id])
        XCTAssertEqual(plan.reasons.count,2)
        try book.planShortWork(request,at:at)
        book.spare.runs[0].turns[0].response="By the river"
        book.spare.runs[0].request.input = .type
        book.spare.runs[0].turns[0].rewrite="We counted forty responses at the river."
        book.spare.runs[0].pause(at.addingTimeInterval(43))
        let data=try JSONEncoder().encode(book)
        var saved=try JSONDecoder().decode(Notebook.self,from:data)
        XCTAssertEqual(saved.spare.active?.remaining(at.addingTimeInterval(150)),377)
        saved.spare.runs[0].since=at.addingTimeInterval(151)
        try saved.submitShortWork(item.id,at:at.addingTimeInterval(165))
        XCTAssertNil(saved.spare.active)
        let requestBody=try XCTUnwrap(saved.spare.pending.first?.command["proposal"]?.object)
        XCTAssertEqual(requestBody["answer"]?.object["seconds"],.int(57))
        XCTAssertEqual(requestBody["answer"]?.object["response"],.string("By the river"))
        XCTAssertEqual(requestBody["effect"]?.object["text"],.string("We counted forty responses at the river."))
        XCTAssertEqual(saved.note(noteID)?.textBlock()?.text,"We counted forty responses.")
        XCTAssertThrowsError(try saved.submitShortWork(item.id))
    }
    func testOfflineCardsGiveAnExactFiniteCountAndDoNotPullInNewWork() throws {
        var book=Notebook(account:account())
        book.spare.items=[work(.card,60,"A"),work(.card,60,"B"),work(.exercise,180)]
        let request=ShortRequest(selected:[space],offline:true,cards:true)
        try book.planShortWork(request,at:at)
        XCTAssertEqual(book.spare.active?.turns.count,2)
        book.spare.items.append(work(.card,60,"C"))
        book.spare.runs[0].another(at:at.addingTimeInterval(4))
        book.spare.runs[0].complete(.skipped,at:at.addingTimeInterval(9))
        book.spare.runs[0].complete(.missed,at:at.addingTimeInterval(11))
        XCTAssertNil(book.spare.active)
        XCTAssertEqual(book.spare.runs[0].spent,11)
        XCTAssertEqual(book.spare.runs[0].turns.map(\.result),[.skipped,.missed])
        XCTAssertTrue(book.spare.pending.isEmpty)
    }
    func testChangedSourceRetainsEarlierQuestionAndRefusesFutureSelection() throws {
        var book=Notebook(account:account())
        let item=work(.explanation,120)
        book.spare.items=[item]
        let request=ShortRequest(selected:[space])
        try book.planShortWork(request,at:at)
        try book.accept(account(2))
        XCTAssertTrue(ShortPlan(request,book:book).selected.isEmpty)
        book.spare.runs[0].turns[0].response="The west bank"
        try book.submitShortWork(item.id,at:at.addingTimeInterval(37))
        let proposal=try XCTUnwrap(book.spare.pending[0].command["proposal"]?.object)
        XCTAssertEqual(proposal["source"]?.object["revision"],.int(1))
        XCTAssertEqual(proposal["source"],proposal["effect"]?.object["target"])
        XCTAssertTrue(book.validDrafts)
        book.account=nil
        XCTAssertFalse(book.validDrafts)
        XCTAssertFalse(item.visible(in:book))
    }
}
