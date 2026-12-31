import XCTest
@testable import Carry

final class SyncLedgerTests:XCTestCase {
    let owner=newID(),device=newID(),space=newID()
    func account(_ cursor:String="sample.5",device other:String?=nil)->Account {
        Account(version:1,owner:owner,name:"Survey",device:other ?? device,identity:"development",cursor:cursor,
            devices:[],spaces:[Space(id:space,title:"West bank")],notes:[],reviews:[],worker:Worker(status:"disabled",checkedAt:nil))
    }
    func testBackoffSurvivesReopenAndStopsAtFiveAttempts() throws {
        let now=Date()
        var entry=DeliveryEntry(id:newID(),owner:owner,kind:"Note",device:device)
        for delay in [2,8,30,120] {
            entry.begin(device,now:now)
            entry.failed(URLError(.networkConnectionLost),now:now)
            entry=try JSONDecoder().decode(DeliveryEntry.self,from:JSONEncoder().encode(entry))
            XCTAssertFalse(entry.automatic(now.addingTimeInterval(Double(delay-1))))
            XCTAssertTrue(entry.automatic(now.addingTimeInterval(Double(delay))))
        }
        entry.begin(device)
        entry.failed(CarryIssue.offline)
        XCTAssertTrue(entry.held)
        XCTAssertFalse(entry.automatic(.distantFuture))
        var book=Notebook(account:account())
        book.ledger.entries[entry.id]=entry
        XCTAssertTrue(book.canDeliver(entry.id,manual:true))
        entry.failed(CarryIssue.service("closed","Restore the project."))
        book.ledger.entries[entry.id]=entry
        XCTAssertFalse(book.canDeliver(entry.id,manual:true))
    }
    func testReadingTheQueueDoesNotTurnATemporaryNetworkErrorIntoAHold() throws {
        let write=Write(owner:owner,space:space,title:"River",text:"To send")
        var book=Notebook(account:account(),selected:write.note)
        book.drafts=[Draft(write:write,pending:write,queuedBy:device)]
        var entry=book.delivery(write)
        entry.begin(device);entry.failed(CarryIssue.offline)
        book.ledger.entries[entry.id]=entry
        book.rememberDependencies()
        XCTAssertFalse(try XCTUnwrap(book.ledger.entries[entry.id]).held)
        XCTAssertTrue(try book.queuedSaves(for:owner,now:.distantPast).isEmpty)
        XCTAssertEqual(try book.queuedSaves(for:owner,now:.distantFuture),[write])
    }
    func testStaleCallbackCannotAcknowledgeOrRollBack()throws {
        let write=Write(owner:owner,space:space,title:"Fieldwork",text:"Retain this.")
        var book=Notebook(account:account(),selected:write.note)
        book.drafts=[Draft(write:write,pending:write,queuedBy:device)]
        let reply=Receipt(operation:write.operation,at:125,note:write.note,review:nil,revision:1)
        XCTAssertThrowsError(try book.accept(account("sample.4"),receipt:reply))
        XCTAssertEqual(book.account?.cursor,"sample.5")
        XCTAssertTrue(book.ledger.entries.isEmpty)
        XCTAssertEqual(book.activeChanges.first?.id,write.operation)
        book.account=account("sample.6",device:newID())
        XCTAssertTrue(try book.queuedSaves(for:owner).isEmpty)
        XCTAssertEqual(book.activeChanges.first?.device,device)
        XCTAssertThrowsError(try book.pendingSaves(for:newID()))
        XCTAssertNotNil(book.queue())
        XCTAssertEqual(try book.queuedSaves(for:owner).map(\.operation),[write.operation])
        try book.accept(account("sample.7",device:book.account?.device),receipt:reply)
        XCTAssertEqual(book.ledger.lastAccepted,125)
        XCTAssertEqual(book.ledger.entries[write.operation]?.confirmed?.revision,1)
        XCTAssertTrue(book.activeChanges.isEmpty)
        XCTAssertFalse(book.ledger.valid(nil))
        var invalid=book.ledger
        invalid.entries[write.operation]?.device=newID()
        invalid.entries[newID()]=invalid.entries[write.operation]
        XCTAssertFalse(invalid.valid(book.account))
    }
    func testVerifiedTransferBindsIdentityOffsetAndExactLocalBytes()throws {
        let bytes=Data(repeating:97,count:PackBudget.chunk+1)
        let original=CaptureBody.Original(name:"Survey.txt",bytes:bytes.count,data:bytes,sha256:bytes.sha256)
        let item=QueuedClip(account:account(),title:"Survey",origin:"picked",
            body:CaptureBody(kind:"file",text:"",original:original),space:space)
        let call=try UploadCall(item,account:account(),original:original)
        XCTAssertThrowsError(try UploadCall(item,account:account(device:newID()),original:original))
        func reply(_ n:Int,_ digest:String,_ id:String)->Reply {
            Reply(upload:UploadStatus(transfer:call.transfer,device:id,clip:item.id,prefix:digest,offset:n,expires:5000))
        }
        let end=PackBudget.chunk,hash=Data(bytes.prefix(end)).sha256
        XCTAssertEqual(try call.validated(reply(end,hash,device),original:original).offset,end)
        XCTAssertThrowsError(try call.validated(reply(end,hash,newID()),original:original))
        XCTAssertThrowsError(try call.validated(reply(end,hash,device),original:original,after:end+1))
        XCTAssertThrowsError(try call.validated(reply(end,hash,device),original:original,after:end+2))
        XCTAssertThrowsError(try call.validated(reply(1,Data(bytes.prefix(1)).sha256,device),original:original))
        XCTAssertThrowsError(try call.validated(reply(end,bytes.sha256,device),original:original))
    }
    func testQueuedReceiptIsAtomicAndOldConfirmedRowsAloneArePruned()throws {
        var book=Notebook(account:account())
        let id=newID()
        let entry=DeliveryEntry(id:id,owner:owner,kind:"Calendar",device:device)
        book.ledger.entries[id]=entry
        let reply=Reply(receipt:Receipt(operation:id,note:nil,review:nil,revision:nil))
        XCTAssertThrowsError(try book.acceptQueued(id,reply){draft,_ in
            draft.selected="bad"
            throw CarryIssue.unconfirmed
        })
        XCTAssertNil(book.selected)
        XCTAssertNil(book.ledger.entries[id]?.confirmed)
        for _ in 0..<102 {
            let key=newID()
            try book.ledger.accept(DeliveryEntry(id:key,owner:owner,kind:"Note",device:device),
                Receipt(operation:key,note:newID(),review:nil,revision:1))
        }
        XCTAssertEqual(book.ledger.entries.count,101)
        XCTAssertNotNil(book.ledger.entries[id])
    }
}
