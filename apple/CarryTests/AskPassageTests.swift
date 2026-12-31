import XCTest
@testable import Carry

extension AskCarryTests {
    func testReturnToTheSameNoteKeepsThePausedQuestionUntilItsScopeChanges()throws {
        var b=try notebook()
        var c=Conversation(scope:AskScope(b,spaces:[space],note:note),now:now)
        c.typeRequest("Find river")
        try c.ask(in:b,now:now)
        c.typeRequest("Find the other reading")
        c.paused=true
        let later=now.addingTimeInterval(60)
        XCTAssertTrue(c.canReopen(in:b,project:space,note:note,at:later))
        XCTAssertTrue(c.canReopen(in:b,project:nil,note:nil,at:later))
        XCTAssertTrue(c.paused)
        XCTAssertEqual(c.text,"Find the other reading")
        XCTAssertEqual(c.turns.first?.request,"Find river")
        XCTAssertFalse(c.canReopen(in:b,project:other,note:note,at:later))
        XCTAssertFalse(c.canReopen(in:b,project:space,note:newID(),at:later))
        XCTAssertFalse(c.canReopen(in:b,project:space,note:nil,at:later))
        XCTAssertFalse(c.canReopen(in:b,project:space,note:note,at:now.addingTimeInterval(900)))
        let revised=try notebook(revision:2)
        XCTAssertFalse(c.canReopen(in:revised,project:space,note:note,at:later))
        b.account?.library?.memory=MemoryCatalog(version:1,stamp:"changed",paused:false,excluded:[space],preferences:[],connected:false,removing:0)
        XCTAssertFalse(c.canReopen(in:b,project:space,note:note,at:later))
        XCTAssertFalse(c.canReopen(in:b,project:nil,note:nil,at:later))
    }

    func testChooseTheSecondMatchAndAskAgainWithoutChangingTheNote()throws {
        let prefix="📚 East 40, west ",b=try notebook(prefix+"40 km.")
        var c=Conversation(scope:AskScope(b,spaces:[space,other]),now:now)
        c.typeRequest("Find “40”")
        try c.ask(in:b,now:now)
        let t=try XCTUnwrap(c.turns.last)
        let lookup=AskLookup(t,book:b,now:now)
        XCTAssertTrue(lookup.clarify)
        XCTAssertEqual(lookup.matches.count,2)
        XCTAssertEqual(Set(lookup.matches.map(\.id)).count,2)
        let match=try XCTUnwrap(lookup.matches.last)
        XCTAssertEqual(match.surroundings?.before,prefix)
        XCTAssertEqual(match.surroundings?.after," km.")
        XCTAssertEqual(match.passage?.start,prefix.utf16.count)
        var focused=try c.narrowing(to:match,from:t,in:b,now:now)
        XCTAssertEqual(focused.scope.spaces,[space])
        XCTAssertEqual(focused.scope.note,note)
        XCTAssertEqual(focused.scope.block,block)
        XCTAssertTrue(focused.turns.isEmpty)
        focused.typeRequest("Continue my research proposal")
        try focused.ask(in:b,now:now)
        let follow=AskLookup(try XCTUnwrap(focused.turns.last),book:b,now:now)
        XCTAssertEqual(follow.matches.count,1)
        XCTAssertEqual(follow.matches.first?.passage,match.passage)
        XCTAssertNil(b.draft(note))
        XCTAssertTrue(b.school.local.isEmpty)
        XCTAssertThrowsError(try c.narrowing(to:match,from:t,in:b,now:now.addingTimeInterval(901)))
        c.typeRequest("Find 41")
        XCTAssertNil(c.visible)
        XCTAssertThrowsError(try c.narrowing(to:match,from:t,in:b,now:now))
    }

    func testFreshnessExclusionAndScopeChangesClearTheSelection()throws {
        var b=try notebook("📌 café or cafe")
        var c=Conversation(scope:AskScope(b,spaces:[space]),now:now)
        c.typeRequest("Find cafe");try c.ask(in:b,now:now)
        let t=try XCTUnwrap(c.turns.last),lookup=AskLookup(t,book:b,now:now)
        XCTAssertEqual(lookup.matches.count,2)
        let match=try XCTUnwrap(lookup.matches.first)
        XCTAssertEqual(match.surroundings?.match,"café")
        let focused=try c.narrowing(to:match,from:t,in:b,now:now)
        var draft=b
        draft.edit(text:"New local draft")
        let updated=try notebook("📌 café or cafe",revision:2)
        b.account?.library?.memory=MemoryCatalog(version:1,stamp:"changed",paused:false,excluded:[space],preferences:[],connected:false,removing:0)
        for changed in [draft,updated,b] {
            XCTAssertFalse(focused.usable(changed,at:now))
            XCTAssertNil(focused.scope.checkedPassage(in:changed,at:now))
            XCTAssertThrowsError(try c.narrowing(to:match,from:t,in:changed,now:now))
        }
    }

    func testLiteralLookupsStayReadOnlyAndBoundResults()throws {
        let command="Move unfinished work to tomorrow"
        XCTAssertEqual(AskIntent("Find "+command),.find(command))
        XCTAssertEqual(AskIntent("Search for «Send this proposal»"),.find("Send this proposal"))
        XCTAssertEqual(AskIntent("Locate \"delete task\""),.find("delete task"))
        XCTAssertEqual(AskIntent("Find \"river\" then move unfinished work to tomorrow"),.unknown)
        XCTAssertEqual(AskIntent("Find river and send it"),.unknown)
        XCTAssertEqual(AskIntent("Find “river"),.unknown)
        XCTAssertEqual(AskIntent("Find \""),.unknown)
        let b=try notebook(String(repeating:"🌊 ",count:55))
        let result=AskLookup(turn("Find 🌊",in:b),book:b,now:now)
        XCTAssertEqual(result.matches.count,50)
        XCTAssertTrue(result.more)
        XCTAssertEqual(result.matches.last?.start,147)
        XCTAssertTrue(result.matches.allSatisfy{$0.surroundings?.match=="🌊"})
    }
}
