import XCTest
@testable import Carry

final class FocusTests:XCTestCase {
    let base=FocusAnchor(wall:1_800_000_000_000,continuous:250_000)
    func after(_ seconds:Int64,shift:Int64=0)->FocusAnchor {
        .init(wall:base.wall+(seconds+shift)*1000,continuous:base.continuous+seconds*1000)
    }
    private func task(_ book:inout Notebook,space:String=AgendaStore.local)throws->FocusProgram {
        let entry=try book.schedule(.set(AgendaValue(kind:.task,title:"Check scale",start:AgendaStamp(day:"2027-06-06",zone:"UTC")),space:space))
        return try XCTUnwrap(entry.occurrence(0,in:.current)).focusProgram
    }
    func testShiftWhileRunningAndPausedKeepsMeasuredTimeAndRequiresReview() throws {
        var book=Notebook()
        let program=try task(&book)
        try book.controlFocus(.init(kind:.start,program:program),now:base)
        let started=try XCTUnwrap(book.timer)
        let changed=book.focusTime(for:started,now:after(15,shift:3600))
        XCTAssertTrue(changed.uncertain)
        XCTAssertEqual(started.time(at:changed.at),"24:45")
        XCTAssertThrowsError(try book.controlFocus(.init(kind:.pause),now:after(15,shift:3600)))
        try book.controlFocus(.init(kind:.pause),now:after(16))
        let paused=try XCTUnwrap(book.timer)
        let shifted=book.focusTime(for:paused,now:after(30,shift:-3600))
        XCTAssertTrue(shifted.uncertain)
        XCTAssertEqual(paused.time(at:shifted.at),"24:44")
        XCTAssertTrue(book.focusTime(for:paused,now:.init(wall:base.wall+100_000,continuous:200)).uncertain)
        XCTAssertEqual(book.focusTask(program,zone:TimeZone(identifier:"Asia/Tokyo")!)?.entry,program.entry)
        try book.controlFocus(.init(kind:.resume),now:after(45))
        XCTAssertEqual(book.timer?.time(at:after(100).wall),"23:49")
    }

    func testSpokenTimesUseTheVisibleRoundingAndTheSelectedLocale()throws {
        var book=Notebook()
        let plan=try task(&book)
        try book.controlFocus(.init(kind:.start,program:plan),now:base)
        var timer=try XCTUnwrap(book.timer)
        var region=AccountPreferences.device()
        region.language="fr";region.systemLanguage=false
        let mark=base.wall+15001
        let remaining=timer.spokenTime(at:mark,region:region)
        // CLDR keeps the French seconds and their number together with a nonbreaking space.
        XCTAssertEqual(remaining,"24 minutes et 45\u{00a0}secondes")
        region.language="ar"
        let arabic=timer.spokenTime(at:mark,region:region)
        XCTAssertEqual(arabic,"٢٤ دقيقة و٤٥ ثانية")
        XCTAssertEqual(timer.time(at:mark),"24:45")
        region.language="en"
        XCTAssertTrue(timer.spokenTime(at:mark,region:region).contains("45 seconds"))
        timer.limit=0
        XCTAssertTrue(timer.spokenTime(at:mark,region:region).contains("15 seconds"))
        timer.spent=60_000;timer.paused=true
        XCTAssertEqual(timer.spokenTime(at:mark,region:region),timer.spokenTime(at:mark+30_000,region:region))
    }

    func testCustomExtensionCountsOnlyWorkAndRecordsOptionalEstimates() throws {
        var book=Notebook()
        var p=try task(&book)
        p.mode = .custom;p.work=2
        book.agenda.preferences=DayPreferences(learn:true)
        try book.controlFocus(.init(kind:.start,program:p),now:base)
        XCTAssertThrowsError(try book.controlFocus(.init(kind:.start,program:p),now:base))
        XCTAssertEqual(book.timer?.time(at:after(135).wall),"00:00")
        try book.controlFocus(.init(kind:.extend,minutes:2),now:after(135))
        XCTAssertEqual(book.timer?.time(at:after(135).wall),"02:00")
        try book.controlFocus(.init(kind:.advance,progress:"Started",next:"Read"),now:after(255))
        try book.controlFocus(.init(kind:.advance,progress:"Finished break",next:"Read"),now:after(276))
        try book.controlFocus(.init(kind:.finish,progress:"Mapped",next:"Check units"),now:after(336))
        XCTAssertEqual(book.focusHistory.first?.workTime,300_000)
        XCTAssertEqual(book.focusHistory.first?.restTime,21_000)
        XCTAssertEqual(book.agenda.observations?.map(\.minutes),[5])
        XCTAssertEqual(book.focusTask(p)?.state,.open)
        XCTAssertNil(book.timer)
    }

    private struct LocalVault:SessionVault {
        func session()throws->Session? {nil}
        func replace(with session:Session?)throws {XCTFail("A local timer must not touch sign-in")}
    }

    @MainActor func testClosedWindowOwnsItsTimerUntilFinishedWithoutMovingTheOtherCursor()throws {
        let files=DeviceStore(directory:URL.temporaryDirectory.appending(path:newID()))
        defer {try? FileManager.default.removeItem(at:files.directory)}
        try files.remember(.local)
        var first=Notebook(),other=Notebook()
        first.add();other.add()
        let a=try task(&first),b=try task(&other)
        try files.write(first,session:nil)
        let slot=WindowSlot(id:UUID()),sibling=files.atWindow(slot.id)
        try sibling.write(other,session:nil)
        let editor=Desk(files:files,vault:LocalVault())
        let cursor=Selection(start:4,length:4)
        editor.edit(text:"The west bank rose.",selection:cursor)
        let original=editor.book.local?.write
        weak var closed:Desk?
        // Drain temporary arrays from NSHashTable.allObjects as UIKit does
        // when a window closes before the next event.
        autoreleasepool {
            let second=Desk(files:sibling,vault:LocalVault())
            closed=second
            XCTAssertTrue(second.focusControl(.init(kind:.start,program:b)))
            XCTAssertFalse(editor.focusControl(.init(kind:.start,program:a)))
            XCTAssertEqual(editor.timerWindow,slot)
            XCTAssertTrue(second.focusControl(.init(kind:.pause)))
        }
        XCTAssertNil(closed)
        XCTAssertTrue(try sibling.read(nil).timer?.paused==true)
        XCTAssertFalse(editor.focusControl(.init(kind:.start,program:a)))
        XCTAssertNil(editor.book.timer)
        XCTAssertTrue(editor.canOpenTimer(slot))
        XCTAssertEqual(editor.book.selection,cursor)
        XCTAssertEqual(editor.book.local?.write,original)
        let resumed=Desk(files:sibling,vault:LocalVault())
        XCTAssertTrue(resumed.focusControl(.init(kind:.finish,progress:"Checked both banks",next:"Compare depths")))
        XCTAssertFalse(editor.canOpenTimer(slot))
        XCTAssertNil(editor.timerWindow)
        XCTAssertTrue(editor.focusControl(.init(kind:.start,program:a)))
        XCTAssertEqual(try files.read(nil).timer?.program.entry,a.entry)
        XCTAssertEqual(try files.read(nil).selection,cursor)
        XCTAssertFalse(resumed.focusControl(.init(kind:.start,program:b)))
        XCTAssertEqual(resumed.timerWindow,WindowSlot(id:nil))
        XCTAssertTrue(editor.focusControl(.init(kind:.finish,progress:"Checked both banks",next:"Compare depths")))
        XCTAssertFalse(resumed.canOpenTimer(WindowSlot(id:nil)))
        XCTAssertNil(try files.read(nil).timer)
    }

    func testPendingWindowStartRespectsDeviceProjectAndNewerCompletion()throws {
        let owner=newID(),device=newID(),space=newID()
        func notebook(_ who:String,_ whereID:String,_ project:String)->Notebook {
            Notebook(account:Account(version:1,owner:who,name:"Reader",device:whereID,identity:"development",cursor:"one",
                devices:[],spaces:[Space(id:project,title:"River")],notes:[],reviews:[],worker:Worker(status:"disabled",checkedAt:nil)))
        }
        var saved=notebook(owner,device,space)
        let plan=try task(&saved,space:space)
        try saved.controlFocus(.init(kind:.start,program:plan),now:base)
        let closed=try JSONDecoder().decode(Notebook.self,from:JSONEncoder().encode(saved))
        XCTAssertTrue(notebook(owner,device,space).blockedByTimer(in:closed))
        XCTAssertFalse(notebook(newID(),device,space).blockedByTimer(in:closed))
        XCTAssertFalse(notebook(owner,newID(),space).blockedByTimer(in:closed))
        XCTAssertFalse(notebook(owner,device,newID()).blockedByTimer(in:closed))
        try saved.controlFocus(.init(kind:.finish,progress:"Checked both banks",next:"Compare depths"),now:after(60))
        var current=notebook(owner,device,space)
        current.account?.library=ProjectLibrary(focus:saved.focusHistory,closed:[],activity:[])
        XCTAssertFalse(current.blockedByTimer(in:closed))
    }

    @MainActor func testUnreadableSiblingCannotStartASecondTimer()throws {
        let files=DeviceStore(directory:URL.temporaryDirectory.appending(path:newID()))
        defer {try? FileManager.default.removeItem(at:files.directory)}
        try files.remember(.local)
        var first=Notebook()
        first.add()
        let plan=try task(&first)
        try files.write(first,session:nil)
        let peer=files.directory.appending(path:"local-window-"+UUID().uuidString+".json")
        try Data("broken".utf8).write(to:peer)
        let editor=Desk(files:files,vault:LocalVault())
        XCTAssertFalse(editor.focusControl(.init(kind:.start,program:plan)))
        XCTAssertNil(editor.book.timer)
        XCTAssertNil(editor.timerWindow)
        XCTAssertEqual(try Data(contentsOf:peer),Data("broken".utf8))
        XCTAssertNil(try files.read(nil).timer)
    }

    func testCheckpointDraftRecoveryPauseAndRepeatedSavesKeepTheSameInterval() throws {
        let root=URL.temporaryDirectory.appending(path:newID())
        defer {try? FileManager.default.removeItem(at:root)}
        let files=DeviceStore(directory:root)
        var book=Notebook()
        let program=try task(&book)
        try book.controlFocus(.init(kind:.start,program:program),now:base)
        let initial=try XCTUnwrap(book.timer)
        XCTAssertTrue(book.writeFocusDraft(initial,progress:"Mark 1",at:after(5).wall))
        XCTAssertTrue(book.writeFocusDraft(initial,next:"Check the units",at:after(6).wall))
        XCTAssertTrue(book.timer?.progress.isEmpty==true)
        XCTAssertNil(book.timer?.checkpoints)
        try files.write(book,session:nil)
        var resumed=try files.read(nil)
        XCTAssertEqual(resumed.editingFocus(initial)?.progress,"Mark 1")
        try resumed.controlFocus(.init(kind:.pause),now:after(10))
        let paused=try XCTUnwrap(resumed.timer)
        XCTAssertFalse(resumed.writeFocusDraft(initial,progress:"Stale"))
        let writing=try XCTUnwrap(resumed.editingFocus(paused))
        XCTAssertEqual(writing.next,"Check the units")
        try resumed.controlFocus(.init(kind:.checkpoint,progress:writing.progress,next:writing.next),now:after(20))
        XCTAssertNil(resumed.editingFocus(try XCTUnwrap(resumed.timer)))
        XCTAssertTrue(resumed.separateFocusNotes.isEmpty)
        XCTAssertEqual(resumed.timer?.checkpoints?.first?.elapsed,10000)
        XCTAssertEqual(resumed.timer?.paused,true)
        try resumed.controlFocus(.init(kind:.resume),now:after(30))
        try resumed.controlFocus(.init(kind:.checkpoint,progress:"Mark 2",next:"Compare"),now:after(35))
        XCTAssertEqual(resumed.timer?.checkpoints?.map(\.progress),["Mark 1","Mark 2"])
        XCTAssertEqual(resumed.timer?.checkpoints?.map(\.elapsed),[10000,15000])
        XCTAssertTrue(resumed.timer?.intervals.isEmpty==true)
        try resumed.controlFocus(.init(kind:.finish,progress:"Done reading",next:"Repeat"),now:after(50))
        try files.write(resumed,session:nil)
        let final=try files.read(nil)
        XCTAssertNil(final.timer)
        XCTAssertEqual(final.focusHistory.first?.intervals.count,1)
        XCTAssertEqual(final.focusHistory.first?.checkpoints?.count,2)
        XCTAssertEqual(final.focusHistory.first?.workTime,30000)
        XCTAssertEqual(final.focusTask(program)?.state,.open)
        XCTAssertEqual(final.focusTask(program)?.progress,nil)
    }

    func testCheckpointDraftNeverMovesToADifferentTaskOrAnotherPerson() throws {
        let owner=newID(),space=newID(),device=newID()
        var book=Notebook(account:Account(version:1,owner:owner,name:"Reader",device:device,identity:"development",
            cursor:"test",devices:[],spaces:[Space(id:space,title:"River")],notes:[],reviews:[],worker:Worker(status:"disabled",checkedAt:nil)))
        let program=try task(&book,space:space)
        try book.controlFocus(.init(kind:.start,program:program),now:base)
        let timer=try XCTUnwrap(book.timer)
        XCTAssertTrue(book.writeFocusDraft(timer,progress:"Unsent question",next:"Photograph",at:after(8).wall))
        let draft=try XCTUnwrap(book.editingFocus(timer))
        XCTAssertNil(book.nextStepProposal(draft))
        var peer=timer
        peer.device=newID()
        peer.version+=1
        book.focus.waiting=[]
        book.account?.library=ProjectLibrary(focus:[peer],closed:[],activity:[])
        XCTAssertNil(book.editingFocus(peer))
        XCTAssertEqual(book.separateFocusNotes,[draft])
        let preview=try XCTUnwrap(book.nextStepProposal(draft))
        _=try book.schedule(.mark(.done,preview.task))
        XCTAssertNil(book.nextStepProposal(draft))
        book.account=nil
        XCTAssertFalse(book.validDrafts)
        XCTAssertTrue(book.separateFocusNotes.isEmpty)
        XCTAssertNil(book.nextStepProposal(draft))
    }

    func testLateRecordNeverRetargetsToARescheduledOccurrence() throws {
        let owner=newID(),space=newID(),device=newID()
        var book=Notebook(account:Account(version:1,owner:owner,name:"Reader",device:device,identity:"development",
            cursor:"test",devices:[],spaces:[Space(id:space,title:"River")],notes:[],reviews:[],worker:Worker(status:"disabled",checkedAt:nil)))
        let plan=try task(&book,space:space)
        let first=try XCTUnwrap(book.focusTask(plan))
        try book.controlFocus(.init(kind:.start,program:plan),now:base)
        try book.controlFocus(.init(kind:.checkpoint,progress:"Counts",next:"Check scale"),now:after(6))
        let pending=try XCTUnwrap(book.focus.waiting.last)
        XCTAssertEqual(pending.original,first.original)
        var confirmed=try XCTUnwrap(book.timer)
        confirmed.phase = .finished
        confirmed.progress="Peer finished"
        var next=first.value
        next.start=AgendaStamp(day:"2027-06-07",zone:"UTC")
        _=try book.schedule(.set(next,id:first.entry,space:space,version:first.version))
        XCTAssertNotEqual(book.focusTask(plan)?.original,first.original)
        book.keepLateFocusNote(pending,confirmed:confirmed)
        book.keepLateFocusNote(pending,confirmed:confirmed)
        let recovered=try JSONDecoder().decode(Notebook.self,from:JSONEncoder().encode(book))
        XCTAssertEqual(recovered.focus.drafts?.count,1)
        let original=try XCTUnwrap(recovered.focus.drafts?.first)
        XCTAssertEqual(original.original,first.original)
        XCTAssertEqual(original.progress,"Counts")
        XCTAssertTrue(recovered.separateFocusNotes.isEmpty)
        XCTAssertNil(recovered.nextStepProposal(original))
    }

    func testOfflineChainRestoresAndDoesNotReplayForDifferentOwnerOrDevice() throws {
        let owner=newID(),space=newID(),device=newID()
        var book=Notebook()
        func account(_ owner:String,_ device:String)->Account {
            Account(version:1,owner:owner,name:"Reader",device:device,identity:"development",cursor:"one",
                devices:[],spaces:[Space(id:space,title:"River")],notes:[],reviews:[],worker:Worker(status:"disabled",checkedAt:nil))
        }
        book.account=account(owner,device)
        let program=try task(&book,space:space)
        try book.controlFocus(.init(kind:.start,program:program),now:base)
        try book.controlFocus(.init(kind:.pause),now:after(30))
        try book.controlFocus(.init(kind:.extend,minutes:5),now:after(90))
        let data=try JSONEncoder().encode(book)
        var copy=try JSONDecoder().decode(Notebook.self,from:data)
        XCTAssertTrue(copy.validDrafts)
        XCTAssertEqual(copy.timer?.time(at:after(102).wall),"29:30")
        XCTAssertEqual(copy.focus.waiting.map(\.call.version),[0,1,2])
        XCTAssertNil(copy.agenda.observations)
        let pending=try XCTUnwrap(copy.focus.waiting.first)
        XCTAssertThrowsError(try copy.acceptFocus(pending,reply:JSONDecoder().decode(Reply.self,from:Data("{}".utf8))))
        copy.account=account(owner,newID())
        XCTAssertNotNil(copy.heldFocus)
        XCTAssertNil(copy.timer)
        copy.keepFocusCopy()
        XCTAssertEqual(copy.focus.carried?.first?.spent,30000)
        copy.account=account(newID(),device)
        XCTAssertFalse(copy.validDrafts)
        XCTAssertTrue(copy.focusHistory.isEmpty)
    }
}
