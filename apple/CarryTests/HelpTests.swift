import XCTest
@testable import Carry

final class HelpTests:XCTestCase {
    let directory=FileManager.default.temporaryDirectory.appending(path:newID())
    var files:DeviceStore {DeviceStore(directory:directory)}
    override func tearDownWithError()throws {
        if FileManager.default.fileExists(atPath:directory.path) {try FileManager.default.removeItem(at:directory)}
    }
    func testSyncHelpCountsOnlySafeCategoriesAndOwnerAttempts()throws {
        let now=Date(),id=newID(),owner=newID(),secret="Never show a private name or recording.m4a"
        var first=DeliveryEntry(id:id,owner:owner,kind:secret,device:newID(),target:newID())
        first.begin(first.device,now:now.addingTimeInterval(-4000))
        first.failed(CarryIssue.service("quota",secret))
        var second=DeliveryEntry(id:newID(),owner:owner,kind:secret,device:first.device)
        second.begin(second.device)
        second.failed(URLError(.cannotConnectToHost))
        second.begin(second.device)
        second.failed(CarryIssue.unconfirmed)
        var other=DeliveryEntry(id:newID(),owner:newID(),kind:secret,device:newID())
        other.begin(other.device,now:now.addingTimeInterval(-100_000))
        other.failed(CarryIssue.storage)
        let restored=try JSONDecoder().decode([DeliveryEntry].self,from:JSONEncoder().encode([first,second,other]))
        let summary=SyncHelp(restored,owner:owner,now:now)
        XCTAssertEqual(summary.waiting,2)
        XCTAssertEqual(summary.held,1)
        XCTAssertEqual(summary.retried,1)
        XCTAssertEqual(summary.oldest,"One hour to a day")
        XCTAssertEqual(summary.groups.map(\.problem),[.confirmation,.capacity])
        let message=summary.diagnostics.joined(separator:"\n")
        for privateText in [secret,id,owner,first.device,try XCTUnwrap(first.target),other.owner] {
            XCTAssertFalse(message.contains(privateText))
        }
        second.begin(second.device)
        XCTAssertNil(second.failureCode)
        XCTAssertTrue(SyncHelp([second],owner:owner).groups.isEmpty)
        XCTAssertEqual(SyncProblem(CarryIssue.service(secret,secret)),.service)
        XCTAssertEqual(SyncProblem(URLError(.timedOut)),.connection)
        XCTAssertEqual(SyncProblem(CarryIssue.expired),.access)
    }
    func testReviewLimitsAndExactPlainTextSentOnlyWhenIncluded()throws {
        let context="iPadOS 26\nWaiting for sync: 1"
        XCTAssertNil(SupportMessage(topic:.problem,text:"   few  "))
        let text="The save did not finish."
        let plain=try XCTUnwrap(SupportMessage(topic:.problem,text:"  "+text+"\n"))
        XCTAssertEqual(plain.body,text)
        let extra=try XCTUnwrap(SupportMessage(topic:.access,text:text,diagnostics:context))
        XCTAssertEqual(extra.body,text+"\n\n"+context)
        let long=String(repeating:"🖊",count:1000)
        XCTAssertNotNil(SupportMessage(topic:.installation,text:long))
        XCTAssertNil(SupportMessage(topic:.installation,text:long,diagnostics:context))
        let id=newID()
        let check=try JSONEncoder().encode(SupportRequest(reference:id,message:nil))
        let object=try XCTUnwrap(JSONSerialization.jsonObject(with:check) as? [String:String])
        XCTAssertTrue(object==["action":"support","reference":id])
        XCTAssertTrue(HelpReference.valid(id))
        XCTAssertFalse(HelpReference.valid("../"+id))
        XCTAssertFalse(HelpReference.valid("55555555-5555-1555-8555-555555555555"))
    }
    @MainActor func testOnlyProtectedReferencesPersistWithinAnAccountAndExpire()throws {
        let scope=HelpScope.workspace(String(repeating:"a",count:64))
        let other=HelpScope.workspace(String(repeating:"b",count:64))
        let saved=HelpReference(),newer=HelpReference(),guest=HelpReference()
        try files.rememberHelp(saved,scope:scope)
        try files.atWindow(UUID()).rememberHelp(newer,scope:scope)
        try files.rememberHelp(guest,scope:.local)
        XCTAssertEqual(try files.references(scope).count,2)
        XCTAssertTrue(try files.references(other).isEmpty)
        XCTAssertTrue(try files.references(.locked).isEmpty)
        XCTAssertThrowsError(try files.rememberHelp(saved,scope:.locked))
        XCTAssertThrowsError(try files.rememberHelp(saved,scope:.workspace("../local")))
        XCTAssertThrowsError(try files.rememberHelp(HelpReference(id:"bad key"),scope:scope))
        let ack=SupportResponse(at:Int64(Date().timeIntervalSince1970*1000),until:Int64(Date().addingTimeInterval(60).timeIntervalSince1970*1000),
                                response:"Do not retain these private words.")
        try files.rememberHelp(HelpReference(id:saved.id,receipt:ack),scope:scope)
        let rows=try files.references(scope)
        XCTAssertEqual(rows.count,2)
        XCTAssertTrue(rows[0].confirmed)
        XCTAssertEqual(try files.references(scope,now:Date().addingTimeInterval(61)).count,1)
        let file=directory.appending(path:"support-"+String(repeating:"a",count:64)+".json")
        let records=try XCTUnwrap(JSONSerialization.jsonObject(with:Data(contentsOf:file)) as? [[String:Any]])
        XCTAssertTrue(records.allSatisfy{Set($0.keys)==["id","until","confirmed"]})
        try files.rememberHelp(newer,scope:scope,forget:true)
        XCTAssertEqual(try files.references(scope).count,1)
        try files.clearRemovedWorkspace(String(repeating:"a",count:64))
        XCTAssertFalse(FileManager.default.fileExists(atPath:file.path))
        XCTAssertTrue(try files.references(scope).isEmpty)
        XCTAssertEqual(try files.references(.local).count,1)
        try files.rememberHelp(guest,scope:.local,forget:true)
        XCTAssertTrue(try files.references(.local).isEmpty)
    }
    @MainActor func testRefusesSymlinksAndPreservesAnOlderReferenceWhenTheListIsFull()throws {
        let key=String(repeating:"c",count:64),scope=HelpScope.workspace(key)
        let target=directory.appending(path:"support-local.json")
        let pointer=directory.appending(path:"support-"+key+".json")
        try files.rememberHelp(HelpReference(),scope:.local)
        try FileManager.default.createSymbolicLink(at:pointer,withDestinationURL:target)
        XCTAssertThrowsError(try files.references(scope))
        XCTAssertThrowsError(try files.rememberHelp(HelpReference(),scope:scope))
        XCTAssertEqual(try files.references(.local).count,1)
        try FileManager.default.removeItem(at:pointer)
        let first=HelpReference()
        try files.rememberHelp(first,scope:scope)
        for _ in 1..<20 {try files.rememberHelp(HelpReference(),scope:scope)}
        XCTAssertThrowsError(try files.rememberHelp(HelpReference(),scope:scope))
        XCTAssertTrue(try files.references(scope).last?.id==first.id)
        try files.rememberHelp(first,scope:scope,forget:true)
        try files.rememberHelp(HelpReference(),scope:scope)
        XCTAssertEqual(try files.references(scope).count,20)
    }
}
