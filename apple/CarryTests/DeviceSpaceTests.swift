import XCTest
@testable import Carry

extension LastBarTests {
    private func storageRoot()throws->URL {
        let root=FileManager.default.temporaryDirectory.appending(path:newID())
        try FileManager.default.createDirectory(at:root,withIntermediateDirectories:false)
        addTeardownBlock{try FileManager.default.removeItem(at:root)}
        return root
    }
    func testStorageReviewCountsFilesOnceAndKeepsSharedAndRequiredReadings()throws {
        let root=try storageRoot(),login=session
        let store=DeviceStore(directory:root),vault=PackFiles(login,root:root)
        let original=Data("Current map".utf8),extra=Data("Optional field guide".utf8)
        let a=source(original),b=source(extra)
        var book=notebook([a,b]),plan=options
        plan.include=[a.file];plan.extra=[b.file]
        var pack=try PackProposal(book.current!,options:plan,book:book).prepare(book)
        pack.update(.ready)
        try book.recordPack(pack)
        try store.write(book,session:login)
        try vault.prepare()
        for item in pack.entries {try (item.required ? original:extra).write(to:vault.original(item))}
        let optional=try XCTUnwrap(pack.entries.first{!$0.required})
        try Data([4,5]).write(to:vault.partial(optional,pack:pack.id))
        let summary=try DeviceSpace(book,store:store,session:login)
        XCTAssertFalse(summary.incomplete)
        XCTAssertGreaterThan(summary.notebook,0)
        XCTAssertEqual(summary.readings,original.count+extra.count)
        XCTAssertEqual(summary.partials,2)
        XCTAssertEqual(summary.removable,extra.count+2)
        XCTAssertEqual(summary.extras.first?.items,[optional])
        XCTAssertEqual(summary.shared,0)
        plan.extra=[];plan.include=[b.file]
        var duplicate=try PackProposal(book.current!,options:plan,book:book).prepare(book)
        duplicate.update(.ready)
        try book.recordPack(duplicate)
        let both=try DeviceSpace(book,store:store,session:login)
        XCTAssertEqual(both.readings,summary.readings)
        XCTAssertEqual(both.shared,extra.count)
        XCTAssertTrue(both.extras.isEmpty)
        XCTAssertEqual(try vault.read(optional),extra)
    }
    func testStorageReviewProtectsAnotherWindowDraftAndFailsClosedOnUnreadableWindows()throws {
        let root=try storageRoot(),login=session
        let store=DeviceStore(directory:root),vault=PackFiles(login,root:root)
        let data=Data("An observation".utf8),file=source(data)
        var book=notebook([file]),plan=options
        plan.extra=[file.file]
        var pack=try PackProposal(book.current!,options:plan,book:book).prepare(book)
        pack.update(.ready)
        try book.recordPack(pack);try store.write(book,session:login)
        try vault.prepare()
        let item=try XCTUnwrap(pack.entries.first)
        try data.write(to:vault.original(item))
        XCTAssertEqual(try DeviceSpace(book,store:store,session:login).removable,data.count)
        let other=store.atWindow(UUID())
        var sibling=book
        sibling.edit(text:"Saved in the second window")
        let citation:SectionBlock=["kind":.string("annotation"),"id":.string(newID()),
            "evidence":.object(["file":.string(file.file),"revision":.string(file.revision)])]
        sibling.drafts[0].write.blocks=book.current!.blocks+[citation]
        try other.write(sibling,session:login)
        let guarded=try DeviceSpace(book,store:store,session:login)
        XCTAssertFalse(guarded.incomplete)
        XCTAssertEqual(guarded.removable,0)
        XCTAssertTrue(sibling.protectedReadings.contains(file.id))
        try Data([0]).write(to:other.notebookLocation(login))
        let unknown=try DeviceSpace(book,store:store,session:login)
        XCTAssertTrue(unknown.incomplete)
        XCTAssertEqual(unknown.removable,0)
        XCTAssertEqual(try vault.read(item),data)
    }
    func testStorageReviewScopesInboxAndVoiceAndExcludesExpiredOrOtherAccounts()throws {
        let root=try storageRoot(),login=session,book=notebook([])
        let store=DeviceStore(directory:root)
        try store.write(book,session:login)
        let inbox=DeviceInbox(session:login,root:root)
        let item=try inbox.keep(PickedSource(name:"Course.txt",bytes:Data([65,66,67])),origin:"picked")
        let voice=DeviceInbox(session:login,root:root,voice:true)
        try voice.prepare()
        try Data([1,2]).write(to:voice.folder.appending(path:newID()+".m4a"))
        let guest=DeviceInbox(session:nil,root:root)
        _=try guest.keep(PickedSource(name:"Private.txt",bytes:Data(repeating:97,count:40)),origin:"picked")
        let active=try DeviceSpace(book,store:store,session:login)
        XCTAssertEqual(active.imports,3)
        XCTAssertEqual(active.recordings,2)
        XCTAssertEqual(active.recordingCount,1)
        XCTAssertEqual(try inbox.read(item),Data([65,66,67]))
        let local=try DeviceSpace(Notebook(),store:store,session:nil)
        XCTAssertEqual(local.imports,40)
        XCTAssertEqual(local.recordings,0)
        XCTAssertTrue(local.extras.isEmpty)
        XCTAssertThrowsError(try DeviceSpace(book,store:store,session:nil))
        XCTAssertThrowsError(try DeviceSpace(book,store:store,session:Session(owner:newID(),origin:login.origin,token:newID())))
        var expired=login;expired.expiresAt=1
        XCTAssertThrowsError(try DeviceSpace(book,store:store,session:expired))
    }
}
