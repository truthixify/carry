import XCTest
@testable import Carry

final class SyncExchangeTests:XCTestCase {
    let owner=newID(),device=newID(),space=newID(),note=newID(),block=newID(),tag=String(repeating:"A",count:43)
    var clock:Date {Date(timeIntervalSince1970:100)}
    func row(_ n:Int)->ActivityEvent {
        ActivityEvent(id:newID(),space:space,label:"Edited paragraph",by:"iPad",at:Int64(n),note:note,revision:n)
    }
    func edition(_ n:Int)->Note {
        Note(id:note,space:space,title:"Rain",blocks:[["id":.string(block),"kind":.string("text"),"text":.string("Rain \(n)")]],
            revision:n,updatedAt:Int64(n),updatedBy:"iPad",device:device)
    }
    func base()->Account {
        Account(version:1,owner:owner,name:"Reader",device:device,identity:"development",cursor:"scope.30",
            devices:[Device(id:device,label:"iPad",seen:33)],spaces:[Space(id:space,title:"Storms")],
            notes:[edition(30)],reviews:[],worker:Worker(status:"disabled",checkedAt:nil),
            library:ProjectLibrary(closed:[],activity:(1...30).reversed().map(row)),offlineUntil:clock.alertMS,syncTag:tag)
    }
    func patch(_ account:Account,device remote:String?=nil,from:String="scope.30",to:String="scope.31",
               reset:Bool=false,includeRemoved:Bool=false)->SyncPatch {
        SyncPatch(version:1,owner:account.owner,device:remote ?? device,from:from,cursor:to,tag:tag,
            notes:[edition(31)],removed:includeRemoved ? [note]:[],hiddenSpaces:[],devices:account.devices,
            offlineUntil:clock.addingTimeInterval(86400).alertMS,replace:nil,activity:[row(31)],reset:reset ? [space]:[])
    }
    func testIndexLimitsAndCursorReplay()throws {
        let account=base()
        let hint=try XCTUnwrap(SyncRequest(account,now:clock))
        XCTAssertEqual(hint.recent,[account.library!.activity[0].id])
        XCTAssertTrue(hint.renew==true)
        XCTAssertFalse(try hint.header().contains("Rain"))
        let delta=patch(account)
        let new=try delta.merge(account)
        XCTAssertEqual(new.notes.count,1)
        XCTAssertEqual(new.notes[0].revision,31)
        XCTAssertEqual(new.library?.activity.compactMap(\.revision),Array((2...31).reversed()))
        XCTAssertThrowsError(try delta.merge(new))
        XCTAssertThrowsError(try patch(account,device:newID()).merge(account))
        XCTAssertThrowsError(try patch(account,to:"scope.29").merge(account))
        XCTAssertThrowsError(try patch(account,to:"next.31").merge(account))
        XCTAssertThrowsError(try patch(account,includeRemoved:true).merge(account))
        XCTAssertEqual(try patch(account,reset:true).merge(account).library?.activity.count,1)
    }
    func testDropFormerProjectRetainOnlyLocalContributionAndRespectFreshActivation()throws {
        let account=base()
        var book=Notebook(account:account,selected:note)
        book.edit(text:"Work waiting here")
        let queued=try XCTUnwrap(book.queue())
        let delta=SyncPatch(version:1,owner:owner,device:device,from:account.cursor,cursor:"scope.31",tag:"next",
            notes:[],removed:[note],hiddenSpaces:[space],devices:account.devices,offlineUntil:clock.alertMS,
            replace:.init(spaces:[],worker:account.worker,reviews:[],library:ProjectLibrary(closed:[],activity:[])),activity:nil,reset:nil)
        let updated=try delta.merge(account)
        try book.accept(updated)
        XCTAssertTrue(updated.notes.isEmpty)
        XCTAssertTrue(updated.spaces.isEmpty)
        XCTAssertTrue(updated.library!.activity.isEmpty)
        XCTAssertEqual(book.local?.pending?.operation,queued.operation)
        let offer=SyncOffer(owner:owner,device:device,from:account.cursor,cursor:"scope.31",bytes:4_000_000,full:true)
        XCTAssertTrue(offer.matches(account))
        XCTAssertFalse(offer.matches(updated))
    }
}
