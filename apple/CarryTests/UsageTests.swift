import XCTest
@testable import Carry

final class UsageTests:XCTestCase {
    func testAReleasedUploadKeepsItsLocalBytesAndRequiresAnExplicitRetry()throws {
        let account=Account(version:1,owner:newID(),name:"Researcher",device:newID(),identity:"development",cursor:"c",
            devices:[],spaces:[Space(id:newID(),title:"Fieldwork")],notes:[],reviews:[],worker:Worker(status:"disabled",checkedAt:nil))
        var book=Notebook(account:account)
        let bytes=Data(repeating:65,count:PackBudget.chunk+10)
        let file=CaptureBody.Original(name:"River.txt",bytes:bytes.count,data:bytes,sha256:bytes.sha256)
        let capture=QueuedClip(account:account,title:"River",origin:"picked",
                               body:CaptureBody(kind:"file",text:"",original:file),space:account.spaces[0].id)
        book.localCaptures=[capture]
        let id=try XCTUnwrap(capture.call.operation)
        var entry=try XCTUnwrap(book.delivery(capture))
        entry.offset=PackBudget.chunk
        book.ledger.entries[id]=entry
        let row=UploadReservation(transfer:id,clip:capture.id,stamp:newID(),size:bytes.count,received:PackBudget.chunk,expires:100)
        XCTAssertTrue(row.matches(capture,account:account))
        let wrong=UploadReservation(transfer:id,clip:newID(),stamp:newID(),size:bytes.count,received:0,expires:100)
        XCTAssertThrowsError(try book.holdUpload(wrong,at:0))
        XCTAssertTrue(book.eligibleClips.count==1)
        try book.holdUpload(row,at:0)
        XCTAssertTrue(book.eligibleClips.isEmpty)
        XCTAssertEqual(book.ledger.entries[id]?.offset,PackBudget.chunk)
        XCTAssertNotNil(book.clips[0].problem)
        book.confirmRelease(row)
        let restored=try JSONDecoder().decode(Notebook.self,from:JSONEncoder().encode(book))
        XCTAssertEqual(restored.ledger.entries[id]?.offset,0)
        XCTAssertEqual(restored.clips.first?.call.command?.body?.original?.data,bytes)
        XCTAssertTrue(restored.eligibleClips.isEmpty)
        XCTAssertFalse(try XCTUnwrap(restored.delivery(capture)).automatic(.distantFuture))
        XCTAssertEqual(restored.clips.first?.call.operation,id)
    }
    func testForecastWarningsStaySeparateFromUnavailableOrZeroCapacity() throws {
        let record=Data(#"""
        {
          "at":123, "reset":456, "remote":"available", "paused":["speech"],
          "storage":[
            {"kind":"files","used":5,"limit":10,"unit":"bytes","state":"available"},
            {"kind":"uploads","used":14,"limit":10,"unit":"bytes","state":"full"}],
          "daily":[
            {"kind":"listen","used":5,"limit":0,"unit":"seconds","state":"unavailable"},
            {"kind":"search","used":8,"limit":10,"unit":"requests","state":"near"}],
          "worker":{"reserved":5,"active":1,"status":"ready","through":700},
          "attempts":[{"mode":"private","cpuMs":13,"elapsedMs":25,"transfer":5,"stored":0,"checks":1,"pending":0,"estimate":1.25,"observed":120}],
          "queued":3,"voiceQueued":0,"uploads":1,"projects":[]
        }
        """#.utf8)
        let account=try JSONDecoder().decode(AccountUsage.self,from:record)
        XCTAssertEqual(account.warnings.map(\.id),["uploads","search"])
        XCTAssertEqual(account.daily.map(\.proportion),[0,0.8])
        XCTAssertEqual(account.storage.map(\.proportion),[0.5,1])
        XCTAssertEqual(account.worker.through,700)
        XCTAssertEqual(account.paused,["speech"])
        var activity=try XCTUnwrap(account.attempts.first)
        XCTAssertEqual(activity.usd,Decimal(125)/10000)
        for invalid in [-1.0,Double.infinity,Double.nan] {
            activity.estimate=invalid
            XCTAssertNil(activity.usd)
        }
    }
}
