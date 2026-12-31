import XCTest
@testable import Carry

final class LocalWorkTests:RequestExamples {
    func testReviewOnlyChangesInsideTheSelectedOwnerAndProject()throws {
        var b=try notebook()
        let selection=PersonalSelection(projects:[space])
        func work(_ filter:PersonalSelection?)throws->LocalWork {
            try XCTUnwrap(LocalWork(b,owner:owner,device:device,selection:filter,now:now))
        }
        XCTAssertTrue(try work(nil).empty)
        let marker=try b.markMoment(note:note,at:0)
        b.edit(text:"Draft still on the device")
        let next=try XCTUnwrap(b.account?.notes.first{$0.space==other})
        b.selected=next.id
        b.edit(text:"Other project")
        let local=try work(selection)
        XCTAssertEqual(local.items.map(\.kind),[.note,.lecture])
        XCTAssertEqual(local.items.map(\.key),[note,marker])
        XCTAssertEqual(local.pending,0)
        XCTAssertEqual(try work(nil).items.count,3)
        XCTAssertEqual(try work(PersonalSelection(projects:[other])).items.map(\.key),[next.id])
        XCTAssertTrue(try work(PersonalSelection()).empty)
        XCTAssertNil(LocalWork(b,owner:newID(),device:device,now:now))
        XCTAssertNil(LocalWork(b,owner:owner,device:newID(),now:now))
        XCTAssertNil(LocalWork(b,owner:owner,device:device,now:now.addingTimeInterval(172800)))
        XCTAssertNil(LocalWork(Notebook(),owner:"guest",device:device,now:now))
        XCTAssertTrue(b.activeChanges.isEmpty)
        XCTAssertEqual(b.text,"Other project")
    }
    func testReviewShowsChangesAfterQueueingAlongsideThePendingReceipt()throws {
        var b=try notebook()
        b.edit(text:"First edit")
        let queued=try XCTUnwrap(b.draft(note)?.write)
        b.drafts[0].pending=queued
        b.drafts[0].queuedBy=device
        let status=try XCTUnwrap(LocalWork(b,owner:owner,device:device,now:now))
        XCTAssertEqual(status.pending,1);XCTAssertTrue(status.items.isEmpty)
        b.edit(text:"Second local edit")
        let edited=try XCTUnwrap(LocalWork(b,owner:owner,device:device,now:now))
        XCTAssertEqual(edited.pending,1)
        XCTAssertEqual(edited.items.map(\.key),[note])
        XCTAssertEqual(b.local?.pending,queued)
        XCTAssertEqual(b.local?.write.text,"Second local edit")
        let excluded=try XCTUnwrap(LocalWork(b,owner:owner,device:device,selection:.init(projects:[other]),now:now))
        XCTAssertTrue(excluded.empty)
    }
}
