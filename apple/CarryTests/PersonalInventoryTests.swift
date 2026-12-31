import XCTest
@testable import Carry

final class PersonalInventoryTests:XCTestCase {
    private let first=newID(),second=newID()
    private func sample(_ ids:[String]?=nil,originals:Int=1,voice:Int=1)->PersonalInventory {
        let counts=PersonalInventory.Counts(notes:2,versions:3,annotations:2,citations:0,pages:1,originals:1,
            recordings:1,calendar:2,focus:1,tools:1,voice:voice,practice:3,lecture:1,decisions:1,sheets:1,scans:0,latestNote:900)
        return PersonalInventory(revision:7,includes:.init(history:true,audio:true,inbox:true),
             projects:(ids ?? [first,second]).map{.init(id:$0,counts:counts)},
             unfiled:.init(items:2,originals:originals,recordings:1))
    }

    func testOnlyReviewedProjectsRevisionAndCountsCanMatch()throws {
        let selected=PersonalSelection(projects:[first,second],history:true,audio:true,inbox:true)
        let receipt=PersonalCopy(id:newID(),digest:String(repeating:"a",count:64),created:1000,expires:600000,bytes:99,
            projects:2,notes:4,versions:6,originals:3,recordings:3,tools:2,pages:2,omissions:[])
        func valid(_ details:PersonalInventory,_ options:PersonalSelection?=nil,_ revision:Int=7)->Bool {
            details.matches(receipt,selection:options ?? selected,order:[first,second],revision:revision)
        }
        XCTAssertTrue(valid(sample()))
        XCTAssertFalse(valid(sample(),nil,8))
        XCTAssertFalse(valid(sample([first,newID()])))
        XCTAssertFalse(valid(sample([first,first])))
        XCTAssertFalse(valid(sample([second,first])))
        XCTAssertFalse(valid(sample(originals:2)))
        XCTAssertFalse(valid(sample(originals:-1)))
        XCTAssertFalse(valid(sample(voice:2)))
        XCTAssertFalse(valid(sample(voice:Int.max)))
        var disabled=selected
        disabled.audio=false
        XCTAssertFalse(valid(sample(),disabled))
        disabled=selected;disabled.inbox=false
        XCTAssertFalse(valid(sample(),disabled))
        disabled=selected;disabled.history=false
        XCTAssertFalse(valid(sample(),disabled))
        disabled=selected;disabled.projects=[first]
        XCTAssertFalse(valid(sample(),disabled))
    }

    func testLegacyReceiptStillRequiresVerifiedBytes()throws {
        let bytes=Data([0x50,0x4b,3,4,1,2,3])
        let copy=PersonalCopy(id:newID(),digest:bytes.sha256,created:1000,expires:600000,bytes:bytes.count,
                              projects:0,notes:0,versions:0,originals:0,recordings:0,tools:0,pages:0,omissions:[])
        XCTAssertNil(copy.inventory)
        var download=try PersonalDownload(copy)
        try download.accept(.init(offset:4,data:bytes.prefix(4),done:false))
        XCTAssertThrowsError(try download.finish())
        XCTAssertThrowsError(try download.accept(.init(offset:4,data:bytes.prefix(4),done:false)))
        try download.accept(.init(offset:bytes.count,data:bytes.suffix(3),done:true))
        XCTAssertEqual(try download.finish().bytes,bytes)
        var changed=try PersonalDownload(copy)
        try changed.accept(.init(offset:bytes.count,data:Data([0x50,0x4b,3,4,1,2,4]),done:true))
        XCTAssertThrowsError(try changed.finish())
    }
}
