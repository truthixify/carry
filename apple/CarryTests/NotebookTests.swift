import XCTest
@testable import Carry

final class NotebookTests: XCTestCase {
    func sample() throws -> Data {
        let path = try XCTUnwrap(Bundle(for:Self.self).url(forResource:"mixed",withExtension:"json"))
        return try Data(contentsOf:path)
    }

    func account(_ owner: String, notes: [Note] = []) -> Account {
        Account(version:1,owner:owner,name:"Testing",device:newID(),identity:"development",cursor:"first",
                devices:[],spaces:[],notes:notes,reviews:[],worker:Worker(status:"disabled",checkedAt:nil))
    }

    func testWorkerChecksAreScopedToASavedRevision() throws {
        let decoder = JSONDecoder()
        let note = try decoder.decode(Note.self,from:sample())
        let original = account(newID(),notes:[note])
        func book(_ worker:Worker) -> Notebook {
            let user = Account(version:1,owner:original.owner,name:"Lake",device:original.device,identity:"development",
                               cursor:"1",devices:[],spaces:[],notes:[note],reviews:[],worker:worker)
            return Notebook(account:user,selected:note.id)
        }
        XCTAssertNil(book(original.worker).countMode)
        var worker = try decoder.decode(Worker.self,from:Data(#"{"status":"waiting","checks":"simulation"}"#.utf8))
        var editable = book(worker)
        XCTAssertEqual(editable.countMode,"simulation")
        editable.edit(text:"Only here")
        XCTAssertNil(editable.countMode)
        let bytes = try JSONSerialization.data(withJSONObject:[
            "operation":newID(),"note":note.id,"revision":note.revision,"state":"waiting","saved":false,
            "check":"simulation","running":true
        ])
        worker.jobs = [try decoder.decode(WorkerJob.self,from:bytes)]
        XCTAssertEqual(worker.pendingCount?.label,"Counting")
        XCTAssertNil(book(worker).countMode)
        let done = WorkerJob(operation:newID(),note:note.id,state:"done",revision:note.revision,
                             saved:true,check:"simulation",result:TextCount(words:1,characters:5))
        worker.jobs = [done]
        let restored = try decoder.decode(Notebook.self,from:JSONEncoder().encode(book(worker)))
        XCTAssertEqual(restored.account?.worker.jobs?.first?.result?.label,"1 word · 5 characters")
        XCTAssertNil(restored.countMode)
        worker.jobs = [WorkerJob(operation:newID(),note:note.id,state:"cancelled",revision:note.revision,
                                 saved:false,check:"simulation")]
        XCTAssertEqual(book(worker).countMode,"simulation")
        worker.checks = "unsupported"
        XCTAssertNil(book(worker).countMode)
    }

    func testMixedDocumentKeepsAllContent() throws {
        let bytes = try sample()
        let note = try JSONDecoder().decode(Note.self,from:bytes)
        let original = try JSONSerialization.jsonObject(with:bytes) as? NSDictionary
        let result = try JSONSerialization.jsonObject(with:JSONEncoder().encode(note)) as? NSDictionary
        XCTAssertNotNil(original)
        XCTAssertEqual(original,result)
        XCTAssertEqual(note.textBlock()?.text,"Bẹ́ẹ̀ ni.\n水の深さ · 1.5 m")
        XCTAssertEqual(note.updatedAt,1798416000123)
    }

    func testNewEnrollmentPausesOnlyPreviouslyQueuedSaves() throws {
        let owner = newID()
        let first = account(owner)
        var book = Notebook(account:first)
        book.add(title:"Reeds",text:"One")
        let offered = try XCTUnwrap(book.queue())
        book.edit(text:"One more")
        let editedID = book.selected
        book.add(title:"Marsh",text:"Mud")
        let second = try XCTUnwrap(book.queue())
        XCTAssertFalse(book.canDiscard)
        XCTAssertEqual(try book.pendingSaves(for:owner).count,2)
        let signedInAgain = account(owner)
        try book.accept(signedInAgain)
        var reopened = try JSONDecoder().decode(Notebook.self,from:JSONEncoder().encode(book))
        XCTAssertTrue(reopened.canDiscard && reopened.savePaused)
        XCTAssertEqual(try reopened.pendingSaves(for:owner),[])
        XCTAssertEqual(reopened.local?.pending,second)
        reopened.selected = editedID
        XCTAssertEqual(reopened.text,"One more")
        XCTAssertEqual(reopened.queue(),offered)
        XCTAssertFalse(reopened.savePaused || reopened.canDiscard)
        XCTAssertEqual(try reopened.pendingSaves(for:owner),[offered])
        XCTAssertThrowsError(try reopened.pendingSaves(for:newID()))
        reopened.drafts[0].queuedBy = nil
        XCTAssertTrue(reopened.drafts[0].paused(on:signedInAgain.device))
    }

    func testPendingSaveIsImmutableAndKeepsTypingAfterReceipt() throws {
        let owner = newID()
        let note = try JSONDecoder().decode(Note.self,from:sample())
        var book = Notebook(account:account(owner,notes:[note]),selected:note.id)
        book.edit(text:"First draft")
        let write = try XCTUnwrap(book.queue())
        book.edit(text:"More typing")
        var reopened = try JSONDecoder().decode(Notebook.self,from:JSONEncoder().encode(book))
        XCTAssertEqual(reopened.queue(),write)
        let wrong = Receipt(operation:newID(),note:note.id,review:nil,revision:4)
        XCTAssertThrowsError(try reopened.accept(account(owner),receipt:wrong))
        XCTAssertThrowsError(try reopened.accept(account(newID())))
        let receipt = Receipt(operation:write.operation,note:note.id,review:nil,revision:4)
        try reopened.accept(account(owner,notes:[note]),receipt:receipt)
        XCTAssertEqual(reopened.text,"More typing")
        XCTAssertEqual(reopened.local?.write.base,4)
        XCTAssertEqual(reopened.local?.write.block,write.block)
        XCTAssertNotEqual(reopened.local?.write.operation,write.operation)
        XCTAssertNil(reopened.local?.pending)
    }

    func testUndoAfterLostReplyUsesAcknowledgedRevisionDespiteLaterRename() throws {
        let owner = newID()
        let note = try JSONDecoder().decode(Note.self,from:sample())
        let original = try XCTUnwrap(note.textBlock())
        var book = Notebook(account:account(owner,notes:[note]),selected:note.id)
        book.edit(text:"Eight birds.")
        let sent = try XCTUnwrap(book.queue())
        book.edit(text:original.text)
        let renamed = Note(id:note.id,space:note.space,title:"After the tide",
                           blocks:[["kind":.string("text"),"id":.string(original.id),"text":.string(sent.text)]],
                           revision:note.revision+2,updatedAt:0,updatedBy:"Web",device:newID())
        let replay = SaveBase(note:note.id,block:original.id,revision:note.revision+1,title:note.title,text:sent.text)
        let receipt = Receipt(operation:sent.operation,note:note.id,review:nil,revision:replay.revision)
        let response = account(owner,notes:[renamed])
        var unrelated = book
        let other = SaveBase(note:newID(),block:original.id,revision:replay.revision,title:"Unrelated",text:sent.text)
        try unrelated.accept(response,receipt:receipt,saveBase:other)
        XCTAssertEqual(unrelated.local?.write.base,note.revision)
        XCTAssertEqual(unrelated.title,note.title)
        try book.accept(response,receipt:receipt,saveBase:replay)
        let next = try XCTUnwrap(book.queue())
        XCTAssertEqual(next.base,note.revision+1)
        XCTAssertEqual(next.text,original.text)
        XCTAssertEqual(next.title,note.title)
        XCTAssertEqual(book.current?.title,renamed.title)
        XCTAssertNotEqual(next.operation,sent.operation)
    }

    func testRecoveryFindsOnlySubmittedSavesAndNeverNavigates() throws {
        let owner = newID()
        var book = Notebook(account:account(owner))
        book.add(title:"Field book",text:"First observation")
        let submitted = try XCTUnwrap(book.queue())
        book.edit(text:"One more observation")
        book.add(title:"A separate draft",text:"Only here")
        let selected = book.selected
        let payload = try JSONEncoder().encode(book)
        var reopened = try JSONDecoder().decode(Notebook.self,from:payload)
        XCTAssertEqual(try reopened.pendingSaves(for:owner),[submitted])
        XCTAssertThrowsError(try reopened.pendingSaves(for:newID()))
        let receipt = Receipt(operation:submitted.operation,note:submitted.note,review:nil,revision:1)
        try reopened.accept(account(owner),receipt:receipt)
        XCTAssertEqual(reopened.selected,selected)
        XCTAssertEqual(reopened.text,"Only here")
        XCTAssertEqual(reopened.draft(submitted.note)?.write.text,"One more observation")
        XCTAssertEqual(reopened.draft(submitted.note)?.write.base,1)
        XCTAssertTrue(try reopened.pendingSaves(for:owner).isEmpty)
        XCTAssertThrowsError(try reopened.accept(account(owner),receipt:receipt))
        XCTAssertEqual(reopened.selected,selected)
    }

    func testRejectsMismatchedQueueBeforeWritingOrRetrying() throws {
        let owner = newID()
        var book = Notebook(account:account(owner))
        book.add(title:"Pond",text:"Calm")
        let sent = try XCTUnwrap(book.queue())
        for key in [\Write.note, \Write.operation, \Write.owner, \Write.space, \Write.block, \Write.action] {
            var corrupt = book
            corrupt.drafts[0].pending?[keyPath:key] = newID()
            XCTAssertNil(corrupt.queue())
            XCTAssertThrowsError(try corrupt.pendingSaves(for:owner))
            XCTAssertThrowsError(try corrupt.accept(account(owner)))
        }
        book.drafts.append(Draft(write:sent))
        XCTAssertThrowsError(try book.pendingSaves(for:owner))
    }

    func testStorageFailureAndSeparateOwners() throws {
        let folder = URL.temporaryDirectory.appending(path:newID())
        defer { try? FileManager.default.removeItem(at:folder) }
        let files = DeviceStore(directory:folder)
        let first = Session(owner:newID(),origin:"https://carry.test",token:newID())
        let second = Session(owner:newID(),origin:first.origin,token:newID())
        let otherServer = Session(owner:first.owner,origin:"https://another.test",token:newID())
        var book = Notebook(account:account(first.owner))
        book.add(title:"Field notes",text:"One 🌱")
        book.selections[book.selected!] = Selection(start:4,length:2)
        try files.write(book,session:first)
        XCTAssertEqual(try files.read(first).selection.range(in:"One 🌱"),NSRange(location:4,length:2))
        XCTAssertNil(try files.read(second).selected)
        XCTAssertNil(try files.read(otherServer).selected)
        XCTAssertNil(try files.read(nil).selected)
        XCTAssertThrowsError(try files.write(book,session:second))
        book.edit(text:"Next value")
        let blocked = folder.appending(path:"file")
        try Data().write(to:blocked)
        XCTAssertThrowsError(try DeviceStore(directory:blocked).write(book,session:first))
        XCTAssertEqual(try files.read(first).text,"One 🌱")
        try files.write(book,session:first)
        XCTAssertEqual(try files.read(first).text,"Next value")
    }

    func testEntrySurvivesAnImmediateColdReadAndFailsClosedOnDamage() throws {
        let folder = URL.temporaryDirectory.appending(path:newID())
        defer { try? FileManager.default.removeItem(at:folder) }
        let files = DeviceStore(directory:folder)
        XCTAssertNil(try files.entry())
        var guest = Notebook()
        guest.add(text:"Marsh grass")
        try files.write(guest,session:nil)
        for entry in [DeviceStore.Entry.local,.account,.locked,.local] {
            try files.remember(entry)
            let reopened = DeviceStore(directory:folder)
            XCTAssertEqual(try reopened.entry(),entry)
            XCTAssertEqual(try reopened.read(nil).text,"Marsh grass")
        }
        try Data("broken".utf8).write(to:folder.appending(path:"entry.json"))
        XCTAssertThrowsError(try files.entry())
        XCTAssertEqual(try files.read(nil).text,"Marsh grass")
    }

    @MainActor func testServiceOriginsAndCallback() throws {
        XCTAssertEqual(try Service.origin("https://example.org/"),"https://example.org")
        for invalid in ["http://example.org","https://a@b.test","https://example.org/path","https://example.org?test=true",""] {
            XCTAssertThrowsError(try Service.origin(invalid))
        }
        XCTAssertEqual(Service.callback,"carrynotes-dev")
        XCTAssertEqual(Bundle.main.object(forInfoDictionaryKey:"CarrySchema") as? Int,1)
        XCTAssertEqual(Bundle.main.bundleIdentifier,"app.carrynotes.workspace.dev")
        XCTAssertEqual(Bundle.main.object(forInfoDictionaryKey:"CFBundleDisplayName") as? String,"Carry")
        XCTAssertTrue(DeviceDelivery.available)
        let types=Bundle.main.object(forInfoDictionaryKey:"CFBundleURLTypes") as? [[String:Any]]
        XCTAssertEqual(types?.compactMap{$0["CFBundleURLSchemes"] as? [String]},[["carrynotes-dev"]])
        XCTAssertEqual(Bundle.main.object(forInfoDictionaryKey:"CFBundleShortVersionString") as? String,"0.2")
    }
}
