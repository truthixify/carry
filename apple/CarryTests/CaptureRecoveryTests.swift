import XCTest
@testable import Carry

extension SyncLedgerTests {
    func testOnlyAnActionableLocalUploadGetsAnAlertAndRetryReplacesItsIdentity()throws {
        let a=account(),at=Date()
        var book=Notebook(account:a)
        let original=Data("Keep the local copy".utf8)
        let file=CaptureBody.Original(name:"Survey.pdf",bytes:original.count,data:original,sha256:original.sha256)
        var clip=QueuedClip(account:a,title:"Sample upload",origin:"picked",
            body:CaptureBody(kind:"file",text:"",original:file),space:space)
        clip.call.command?.capturedAt=at.addingTimeInterval(-20*86400).alertMS
        book.localCaptures=[clip]
        XCTAssertTrue(book.captureDestinationAvailable(clip))
        var entry=try XCTUnwrap(book.delivery(clip))
        entry.begin(device,now:at)
        entry.failed(CarryIssue.offline,now:at)
        book.ledger.entries[entry.id]=entry
        XCTAssertTrue(AlertPlan(book,now:at).events.isEmpty)
        entry.begin(device,now:at)
        entry.failed(CarryIssue.service("missing","Unavailable"),now:at)
        book.ledger.entries[entry.id]=entry
        let plan=AlertPlan(book,now:at)
        XCTAssertEqual(plan.events.count,1)
        XCTAssertTrue(plan.batches.isEmpty)
        let alert=try XCTUnwrap(plan.events.first)
        XCTAssertEqual(alert.ref.id,clip.id)
        XCTAssertEqual(alert.when,at)
        XCTAssertTrue(alert.privateEvent && alert.needed && alert.due(at))
        XCTAssertEqual(book.captureForNotice(alert.ref,now:at)?.id,clip.id)
        XCTAssertEqual(AlertBatch(members:[alert],time:at,held:false).notificationBody(AlertPreferences(privatePreview:false)),
                       "Open Carry to review an update.")
        book.alertJournal.settings=DeviceAlertSettings(notifications:true,permission:.allowed)
        try book.changeAlerts(.init(kind:.preferences,base:0,value:AlertPreferences(modes:["sync":.immediate])))
        let optedIn=AlertPlan(book,now:at)
        XCTAssertEqual(optedIn.batches.first?.refs,[alert.ref])
        XCTAssertEqual(optedIn.batches.first?.category,"open")
        try book.changeAlerts(.init(kind:.mark,items:[alert.ref],action:.dismiss,at:at.alertMS))
        XCTAssertTrue(AlertPlan(book,now:at).batches.isEmpty)
        XCTAssertEqual(book.clips.first?.call.command?.body?.original?.data,original)
        XCTAssertTrue(try XCTUnwrap(book.delivery(clip)).held)
        entry.begin(device,now:at)
        entry.failed(CarryIssue.service("missing","Unavailable"),now:at)
        book.ledger.entries[entry.id]=entry
        XCTAssertNil(book.captureForNotice(alert.ref,now:at))
        XCTAssertEqual(AlertPlan(book,now:at).events.count,1)
        XCTAssertEqual(AlertPlan(book,now:at).batches.count,1)
        book.account=account(device:newID())
        XCTAssertFalse(AlertPlan(book,now:at).events.contains{$0.ref.id==clip.id})
        book.account=nil
        XCTAssertNil(book.captureNotice(clip,now:at))
    }

    func testUnavailableTaskAndProjectCannotRedirectAnOriginalToAnotherProject()throws {
        let a=account()
        let b=Notebook(account:a)
        var clip=QueuedClip(account:a,title:"Stored locally",origin:"typed",body:CaptureBody(kind:"text",text:"Field notes"),
                            space:newID())
        XCTAssertFalse(b.captureDestinationAvailable(clip))
        clip.call.command?.space=space
        clip.call.command?.task=newID()
        XCTAssertFalse(b.captureDestinationAvailable(clip))
        clip.call.command?.task=nil
        XCTAssertTrue(b.captureDestinationAvailable(clip))
        clip.call.owner=newID()
        XCTAssertFalse(b.captureDestinationAvailable(clip))
    }
}
