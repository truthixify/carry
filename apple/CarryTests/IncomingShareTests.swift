import XCTest
import UniformTypeIdentifiers
@testable import Carry

final class IncomingShareTests:XCTestCase {
    private var root:URL!
    private var drop:ShareDrop {ShareDrop(root:root.appending(path:"Extension staging"))}
    private let first=Session(owner:newID(),origin:"https://test.invalid",token:newID())
    private let second=Session(owner:newID(),origin:"https://test.invalid",token:newID())
    private func inbox(_ owner:Session?)->DeviceInbox {DeviceInbox(session:owner,root:root)}
    override func setUpWithError() throws {
        root=URL.temporaryDirectory.appending(path:newID())
        try FileManager.default.createDirectory(at:root,withIntermediateDirectories:false)
    }
    override func tearDownWithError() throws {try FileManager.default.removeItem(at:root)}

    func testSignOutAndAccountSwitchIsolateTheSheet() async throws {
        let firstGrant=try drop.open(first.fileKey)
        let link=try IncomingShare.words("https://example.org/reeds")
        try drop.save(link,with:firstGrant)
        try drop.close()
        XCTAssertThrowsError(try drop.save(IncomingShare.words("Unsent"),with:firstGrant))
        let next=try drop.open(second.fileKey)
        XCTAssertThrowsError(try drop.save(IncomingShare.words("Unsent"),with:firstGrant))
        XCTAssertThrowsError(try drop.collect(firstGrant){_ in XCTFail("Wrong account")})
        XCTAssertEqual(try drop.collect(next){_ in XCTFail("Second account received a link")},0)
        let resumed=try drop.open(first.fileKey)
        XCTAssertNotEqual(resumed.permit,firstGrant.permit)
        do {
            _=try await ShareReceiver.shared.process(drop,grant:resumed,into:inbox(second),known:[])
            XCTFail("An old window cannot receive another owner’s files.")
        } catch CarryIssue.wrongAccount {}
        let items=try await ShareReceiver.shared.process(drop,grant:resumed,into:inbox(first),known:[])
        XCTAssertEqual(items.count,1)
        XCTAssertEqual(items.first?.id,link.id.uuidString.lowercased())
        XCTAssertEqual(try inbox(first).read(XCTUnwrap(items.first)),link.data)
        XCTAssertEqual(try inbox(second).drafts(),[])
        XCTAssertEqual(try inbox(nil).drafts(),[])
    }

    func testInterruptedReviewCanResumeUntilExplicitDismissal() async throws {
        let grant=try drop.open(first.fileKey)
        let original=try IncomingShare.words("Review the reed counts")
        try drop.save(original,with:grant)
        let device=inbox(first)
        let received=try await ShareReceiver.shared.process(drop,grant:grant,into:device,known:[])
        let restored=try await ShareReceiver().process(drop,grant:grant,into:device,known:[])
        XCTAssertEqual(restored,received)
        try device.reviewed(XCTUnwrap(restored.first))
        let remaining=try await ShareReceiver().process(drop,grant:grant,into:device,known:[])
        XCTAssertTrue(remaining.isEmpty)
        XCTAssertEqual(try device.drafts().count,1)
    }

    func testCrashBetweenCopyAndAcknowledgementReplaysOneOriginal() async throws {
        let grant=try drop.open(first.fileKey)
        let original=try IncomingShare(kind:.file,name:"River.txt",data:Data("North 12".utf8))
        try drop.save(original,with:grant)
        try drop.save(original,with:grant)
        struct Interrupted:Error {}
        XCTAssertThrowsError(try drop.collect(grant){share in
            _=try inbox(first).keepShare(share)
            throw Interrupted()
        })
        XCTAssertEqual(try inbox(first).drafts().count,1)
        let copied=try await ShareReceiver.shared.process(drop,grant:grant,into:inbox(first),known:[])
        XCTAssertEqual(try inbox(first).drafts(),copied)
        XCTAssertEqual(try drop.collect(grant){_ in XCTFail("Already collected")},0)
        let item=try XCTUnwrap(copied.first)
        try inbox(first).discard(item)
        try drop.save(original,with:grant)
        let replay=try await ShareReceiver.shared.process(drop,grant:grant,into:inbox(first),known:[item.id])
        XCTAssertTrue(replay.isEmpty)
        XCTAssertEqual(try inbox(first).drafts(),[])
    }

    func testBoundedPreviewPreservesTheWholeFileForExplicitDelivery()throws {
        let text=String(repeating:"Observe the bank.\n",count:24_000)
        let short=IntakeExcerpt("Étude · نهر 12")
        XCTAssertFalse(short.partial)
        XCTAssertEqual(short.first,short.more)
        let preview=IntakeExcerpt(text)
        XCTAssertTrue(preview.partial)
        XCTAssertEqual(preview.first.split(separator:"\n").count,6)
        XCTAssertEqual(preview.more,String(text.prefix(4000)))
        let exact=String(repeating:"👩🏿‍🔬",count:4000)
        XCTAssertFalse(IntakeExcerpt(exact).partial)
        XCTAssertEqual(IntakeExcerpt(exact+"!").more,exact)
        let account=Account(version:1,owner:first.owner,name:"Example",device:newID(),identity:"development",cursor:"p1",
            devices:[],spaces:[],notes:[],reviews:[],worker:Worker(status:"disabled",checkedAt:nil))
        let local=inbox(first)
        let bytes=Data(text.utf8)
        let file=try local.keep(PickedSource(name:"Observations.txt",bytes:bytes),origin:"picked")
        let queued=try local.queued(file,account:account,space:nil)
        XCTAssertEqual(queued.call.command?.body?.original?.data,bytes)
        XCTAssertEqual(queued.call.command?.body?.original?.sha256,bytes.sha256)
    }

    func testIncompleteInboxEntriesLeaveOtherFilesAvailableAndRecoverInPlace()throws {
        let local=inbox(first)
        let good=try local.keep(PickedSource(name:"North.txt",bytes:Data("OK".utf8)),origin:"picked")
        let paused=try local.keep(PickedSource(name:"South.txt",bytes:Data("Pending".utf8)),origin:"picked")
        let record=local.folder.appending(path:paused.id+".json")
        let bytes=local.folder.appending(path:paused.id+".data")
        let metadata=try Data(contentsOf:record)
        try Data("{".utf8).write(to:record,options:.atomic)
        let other=try inbox(second).keep(PickedSource(name:"Second.txt",bytes:Data("Other".utf8)),origin:"picked")
        let inventory=try local.inventory()
        XCTAssertEqual(inventory.items,[good])
        XCTAssertEqual(inventory.unavailable,1)
        XCTAssertEqual(try inbox(second).inventory().items,[other])
        XCTAssertEqual(try inbox(nil).inventory().unavailable,0)
        XCTAssertEqual(try local.read(good),Data("OK".utf8))
        XCTAssertEqual(try Data(contentsOf:bytes),Data("Pending".utf8))
        try metadata.write(to:record,options:.atomic)
        XCTAssertEqual(try local.inventory().unavailable,0)
        XCTAssertTrue(try local.drafts().contains(paused))
        try FileManager.default.removeItem(at:bytes)
        XCTAssertEqual(try local.inventory().items,[good])
        XCTAssertEqual(try local.inventory().unavailable,1)
        XCTAssertThrowsError(try local.read(paused))
        try Data("Pending".utf8).write(to:bytes)
        XCTAssertEqual(try local.inventory().unavailable,0)
        XCTAssertEqual(try local.read(paused),Data("Pending".utf8))
        // Metadata without an original and originals without metadata both
        // survive inspection and are counted independently.
        try FileManager.default.removeItem(at:record)
        XCTAssertEqual(try local.inventory().unavailable,1)
        XCTAssertEqual(try Data(contentsOf:bytes),Data("Pending".utf8))
        try metadata.write(to:record)
        XCTAssertEqual(try local.inventory().unavailable,0)
    }

    func testContentUsesTheCorrectKindAndExplicitTask() throws {
        let task=ProjectTask(title:"Count reeds")
        let space=Space(id:newID(),title:"River",organization:Organization(tasks:[task]))
        let account=Account(version:1,owner:first.owner,name:"Example",device:newID(),identity:"development",cursor:"p1",devices:[],
            spaces:[space],notes:[],reviews:[],worker:Worker(status:"disabled",checkedAt:nil))
        let local=inbox(first)
        let words=try local.keepShare(IncomingShare.words("  Twelve reeds.\n"))
        let link=try local.keepShare(IncomingShare.words("https://example.org/river"))
        let file=try local.keepShare(IncomingShare(kind:.file,name:"reeds.csv",data:Data("n\n12".utf8)))
        XCTAssertTrue(try inbox(second).drafts().isEmpty)
        let queued=try local.queued(words,account:account,space:space.id,task:task.id)
        XCTAssertEqual(queued.call.command?.task,task.id)
        XCTAssertEqual(queued.call.command?.body?.text,"  Twelve reeds.\n")
        XCTAssertEqual(queued.call.command?.body?.kind,"text")
        XCTAssertThrowsError(try local.queued(words,account:account,space:nil,task:task.id))
        XCTAssertThrowsError(try local.queued(words,account:account,space:space.id,task:newID()))
        let address=try local.queued(link,account:account,space:nil,text:"Source")
        XCTAssertEqual(address.call.command?.body?.url,"https://example.org/river")
        XCTAssertEqual(address.call.command?.body?.text,"Source")
        let attachment=try local.queued(file,account:account,space:space.id)
        XCTAssertEqual(attachment.call.command?.body?.original?.data,Data("n\n12".utf8))
        XCTAssertEqual(attachment.call.operation,file.id)
        XCTAssertEqual(attachment.id,file.id)
    }

    func testExpiredShareAndLargeOrUntrustedInputsAreRefused() throws {
        let grant=try drop.open(first.fileKey)
        let next=Date().addingTimeInterval(86401)
        XCTAssertThrowsError(try drop.save(IncomingShare.words("Last item"),with:grant,now:next))
        XCTAssertThrowsError(try drop.open("../another"))
        XCTAssertThrowsError(try IncomingShare.words("file:///tmp/private",linkOnly:true))
        XCTAssertThrowsError(try IncomingShare.words("https://person@example.org",linkOnly:true))
        XCTAssertThrowsError(try IncomingShare.words(String(repeating:"x",count:100001)))
        XCTAssertThrowsError(try IncomingShare(kind:.file,name:"../test.pdf",data:Data([1])))
        XCTAssertThrowsError(try IncomingShare(kind:.file,name:"Notes.pdf",data:Data(repeating:0,count:IncomingShare.maximum+1)))
        XCTAssertEqual(try inbox(first).drafts(),[])
    }

    func testAppleItemProvidersCopyAnOriginalBeforeTheSelectionExpires() async throws {
        let bytes=Data("Site,Count\nS,12".utf8)
        let csv=NSItemProvider()
        let original=root.appending(path:"Reeds.csv")
        try bytes.write(to:original)
        csv.suggestedName="Reeds.csv"
        csv.registerFileRepresentation(forTypeIdentifier:UTType.commaSeparatedText.identifier,
            fileOptions:[],visibility:.all) {done in done(original,false,nil);return nil}
        let item=try await SharedInput.read(csv)
        try? FileManager.default.removeItem(at:original)
        let stored=try inbox(first).keepShare(item)
        XCTAssertEqual(try inbox(first).read(stored),bytes)
        let text=try await SharedInput.read(NSItemProvider(object:"Cold stream" as NSString))
        XCTAssertEqual(text.kind,.text)
        XCTAssertEqual(text.data,Data("Cold stream".utf8))
        let address=try XCTUnwrap(NSURL(string:"https://example.org/field"))
        let link=try await SharedInput.read(NSItemProvider(object:address))
        XCTAssertEqual(link.kind,.link)
        XCTAssertEqual(link.data,Data("https://example.org/field".utf8))
    }
}
