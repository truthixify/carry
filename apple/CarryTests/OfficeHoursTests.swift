import XCTest
@testable import Carry

final class OfficeHoursTests:XCTestCase {
    let owner=newID(),device=newID(),space=newID(),code=newID()
    var account:Account {
        Account(version:1,owner:owner,name:"Host",device:device,identity:"development",cursor:"1",
            devices:[],spaces:[Space(id:space,title:"Private project")],notes:[],reviews:[],worker:Worker(status:"disabled",checkedAt:nil))
    }
    var board:OfficeBoard {
        OfficeBoard(title:"Composition",facts:[OfficeFact(question:"When is the essay due?",statement:"Tuesday at noon.",source:"Guide p3")],edition:1)
    }
    func testOnlyOpaqueAppLinks()throws {
        let link=try XCTUnwrap(OfficeLink.url(code,scheme:"carry-test"))
        XCTAssertEqual(OfficeLink(link,scheme:"carry-test")?.code,code)
        for bad in ["https://hours/","carry-test://bad/","carry-test://hours:12/","carry-test://user@hours/","carry-test://hours/private/"] {
            XCTAssertNil(OfficeLink(URL(string:bad+code)!,scheme:"carry-test"))
        }
        XCTAssertNil(OfficeLink(URL(string:link.absoluteString+"?guest=yes")!,scheme:"carry-test"))
        XCTAssertNil(OfficeLink(URL(string:link.absoluteString+"#note")!,scheme:"carry-test"))
    }
    func testVisitorDraftKeepsOnlyOwnWordsAfterReopen()throws {
        var b=Notebook(account:account)
        var q=VisitorDraft(owner:owner,code:code,edition:1)
        q.question="Does the same deadline apply?"
        try b.keepQuestion(q)
        let data=try JSONEncoder().encode(b)
        XCTAssertFalse(String(decoding:data,as:UTF8.self).contains(code))
        let saved=try XCTUnwrap(JSONDecoder().decode(Notebook.self,from:data).office.questions.first)
        XCTAssertEqual(try saved.submit(code),try q.submit(code))
        XCTAssertThrowsError(try saved.submit(newID()))
        XCTAssertThrowsError(try b.keepQuestion(VisitorDraft(owner:newID(),code:code,edition:1)))
        XCTAssertThrowsError(try b.keepOffice(OfficeDraft(owner:owner,space:newID())))
        q.question=String(repeating:"a",count:1601)
        XCTAssertThrowsError(try q.submit(code))
    }
    func testRejectsExpiredMismatchedAndOverbroadVisitorResponses() {
        let c=OfficeCall(owner:owner,command:OfficeLocation.visit(code).fetch)
        func response(_ q:[OfficeQuestion]=[],at:Int64=Date().alertMS)->OfficeReply {
            OfficeReply(owner:owner,device:device,operation:nil,at:at,rooms:nil,studio:nil,visit:VisitorPage(code:code,board:board,own:q))
        }
        XCTAssertTrue(response().accepts(c,account:account))
        XCTAssertFalse(response(at:Date().addingTimeInterval(8*86400).alertMS).accepts(c,account:account))
        XCTAssertFalse(response().accepts(OfficeCall(owner:newID(),command:c.command),account:account))
        XCTAssertFalse(response().accepts(OfficeCall(owner:owner,command:OfficeLocation.visit(newID()).fetch),account:account))
        let other=OfficeQuestion(id:newID(),question:"Test",state:"queued",at:1,expires:board.expires,member:newID(),group:newID())
        XCTAssertFalse(response([other]).accepts(c,account:account))
    }
    func testPublishingRequiresSourcesAndKeepsPrivateNamesOut()throws {
        var d=OfficeDraft(owner:owner,space:space,value:board)
        XCTAssertTrue(d.value.valid)
        let data=try JSONEncoder().encode(d.command)
        let body=String(decoding:data,as:UTF8.self)
        XCTAssertFalse(body.contains("Private project"))
        XCTAssertFalse(body.contains("edition"))
        d.value.facts[0].source=""
        XCTAssertFalse(d.value.valid)
    }
}
