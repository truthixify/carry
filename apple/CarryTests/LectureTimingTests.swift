import XCTest
@testable import Carry

extension PracticeTests {
    func testMarkerUsesTheExactRepeatedPhraseAndEditorSelection()throws {
        let text="📒 River = 12. Coast = 12."
        let original=Note(id:note,space:space,title:"Chart",blocks:[
            ["kind":.string("text"),"id":.string(block),"text":.string(text)]],
            revision:1,updatedAt:1,updatedBy:"iPad",device:device)
        let matches=LectureValue.matches("12",in:text,limit:3)
        XCTAssertEqual(matches.count,2)
        let last=try XCTUnwrap(matches.last)
        let location=("📒 River = 12. Coast = " as NSString).length
        XCTAssertEqual(last.id.start,location)
        var value=LectureValue(revision:1)
        try value.choose(last,in:text,block:block,words:"12")
        XCTAssertEqual(value.selected(original),"12")
        XCTAssertEqual(value.passage?.start,location)
        XCTAssertThrowsError(try value.choose(last,in:text.replacingOccurrences(of:"12",with:"13"),block:block,words:"12"))
        XCTAssertTrue(LectureValue.matches("river",in:text,limit:5).isEmpty)
        XCTAssertTrue(LectureValue.matches("  ",in:text,limit:5).isEmpty)
        var b=notebook()
        b.documentCursor=[note:SectionCursor(block:block,selection:Selection(start:3,length:3))]
        let selected=try XCTUnwrap(b.selectedLecturePassage(b.current!))
        let marker=try b.markMoment(note:note,at:0,passage:selected)
        XCTAssertEqual(b.localMoment(marker)?.value.selected(b.current!),"Sum")
        b.documentCursor=[note:SectionCursor(block:block,selection:Selection(start:1,length:1))]
        XCTAssertNil(b.selectedLecturePassage(b.current!))
    }

    func testPlaybackChangeRequiresReviewBeforeSendingButDoesNotDiscardWords()throws {
        var book=notebook()
        let id=try book.markMoment(note:note,at:17)
        var active=try XCTUnwrap(book.localMoment(id))
        active.value.recordedHere=true
        active.value.transcript="Loop over every count"
        active.value.question="Does the last one count?"
        let before=active
        active.value.time=15_000
        active.trackWindowChange(from:before)
        XCTAssertTrue(active.needsTimingCheck)
        book.school.local[0]=active
        let data=try JSONEncoder().encode(book)
        var reopened=try JSONDecoder().decode(Notebook.self,from:data)
        var moved=try XCTUnwrap(reopened.localMoment(id))
        XCTAssertFalse(moved.canSend)
        XCTAssertEqual(moved.confirmedWindow?.time,17_000)
        XCTAssertThrowsError(try reopened.queueMoment(moved,explain:true))
        XCTAssertTrue(reopened.school.pending.isEmpty)
        try moved.confirmWindow()
        XCTAssertTrue(moved.canSend)
        let prior=moved
        moved.value.before=2_000
        moved.trackWindowChange(from:prior)
        XCTAssertFalse(moved.canSend)
        moved.value.before=prior.value.before
        XCTAssertTrue(moved.canSend)
        moved.value.audio=LectureValue.Audio(file:newID(),revision:"1")
        moved.trackWindowChange(from:prior)
        XCTAssertTrue(moved.needsTimingCheck)
        XCTAssertEqual(moved.value.transcript,before.value.transcript)
        XCTAssertEqual(moved.value.question,before.value.question)
        try moved.confirmWindow()
        reopened.school.local[0]=moved
        try reopened.queueMoment(moved,explain:true)
        let sent=try XCTUnwrap(reopened.school.pending.first?.call.command["value"]?.object)
        XCTAssertEqual(sent["time"],.int(15_000))
        XCTAssertNil(sent["confirmedWindow"])
        XCTAssertNil(sent["preview"])
    }

    func testLocalTranscriptPreviewCannotReplaceCorrectedWordsWhenTheWindowMoves()throws {
        var value=LectureValue(revision:1,time:10_000,before:1_000,after:1_000)
        value.recordedHere=true;value.transcript="Corrected"
        var d=LectureDraft(id:newID(),space:space,note:note,version:0,value:value,recording:newID())
        let words=SpokenWords(text:"early current later",parts:[
            .init(words:"early",at:8,length:0.1,confidence:1),
            .init(words:"current",at:9.5,length:0.4,confidence:1),
            .init(words:"later",at:11,length:0.1,confidence:1)])
        try d.preparePreview(words)
        XCTAssertEqual(d.preview?.text,"current")
        XCTAssertFalse(d.canSend)
        XCTAssertEqual(d.value.transcript,"Corrected")
        let prior=d
        d.value.time=12_000
        d.trackWindowChange(from:prior)
        XCTAssertThrowsError(try d.acceptPreview())
        XCTAssertEqual(d.value.transcript,"Corrected")
        d.value.time=10_000
        try d.acceptPreview()
        XCTAssertEqual(d.value.transcript,"current")
        XCTAssertNil(d.preview)
        XCTAssertTrue(d.canSend)
    }
}
