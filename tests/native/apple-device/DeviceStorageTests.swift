import XCTest
import PencilKit
import PDFKit
import AVFoundation
import UserNotifications
@testable import Carry

// Hosted in Carry QA, never in the product or an account-bearing app.
// Run each method in a fresh process in the order below.
final class DeviceStorageTests: XCTestCase {
    private struct Evidence: Codable {
        let id: String
        let changed: Date
        let page: String?
        let process: Int32
    }
    private var receipt: URL { URL.applicationSupportDirectory.appending(path:"guest-qa.json") }
    private var files: DeviceStore { DeviceStore() }

    @MainActor func guest() async throws -> Desk {
        guard Bundle.main.bundleIdentifier == "app.carrynotes.workspace.qa",
              Bundle.main.infoDictionary?["CarryOrigin"] as? String == "https://qa.carry.invalid",
              Bundle.main.infoDictionary?["CarryCallback"] as? String == "carrynotes-qa",
              !Platform.simulator else { throw Failure.wrongHost }
        try await Task.sleep(for:.milliseconds(850))
        let desk = Desk()
        guard !desk.locked, desk.session == nil, desk.book.account == nil,
              try files.entry() == .local else { throw Failure.wrongHost }
        // Status reads only. Never request access or change device settings.
        XCTAssertNotEqual(AVCaptureDevice.authorizationStatus(for:.video),.authorized)
        XCTAssertNotEqual(AVCaptureDevice.authorizationStatus(for:.audio),.authorized)
        let settings=await UNUserNotificationCenter.current().notificationSettings()
        XCTAssertTrue(settings.authorizationStatus == .notDetermined || settings.authorizationStatus == .denied)
        return desk
    }

    enum Failure: Error { case wrongHost, unsafeDirectory, stillWritable }
    private enum Platform {
        #if targetEnvironment(simulator)
        static let simulator = true
        #else
        static let simulator = false
        #endif
    }

    @MainActor private var title: String { UIDevice.current.userInterfaceIdiom == .pad ? "Bank height" : "River current" }
    @MainActor private var first: String { title + " measured after dawn." }
    @MainActor private var revised: String { first + " Check again at noon." }
    private let selection = Selection(start:2,length:4)

    // Fail the real protected atomic write. The existing file must remain readable.
    private func refuseWrites(_ operation: () throws -> Void) throws {
        let fm = FileManager.default
        let path = files.directory.path
        let attrs = try fm.attributesOfItem(atPath:path)
        guard attrs[.type] as? FileAttributeType == .typeDirectory,
              let permissions = (attrs[.posixPermissions] as? NSNumber)?.intValue,
              permissions & 0o200 != 0 else { throw Failure.unsafeDirectory }
        try fm.setAttributes([.posixPermissions:permissions & ~0o222],ofItemAtPath:path)
        defer {
            do { try fm.setAttributes([.posixPermissions:permissions],ofItemAtPath:path) }
            catch { XCTFail("Failed to restore QA directory permissions") }
        }
        guard !fm.isWritableFile(atPath:path) else { throw Failure.stillWritable }
        try operation()
    }

    @MainActor private func record(_ desk:Desk) throws {
        let draft = try XCTUnwrap(desk.book.local)
        let proof = Evidence(id:draft.id, changed:draft.changed, page:desk.book.activePage?.id, process:getpid())
        try JSONEncoder().encode(proof).write(to:receipt,options:[.atomic,.completeFileProtection])
    }

    @MainActor private func confirm(_ desk:Desk) throws {
        let proof = try JSONDecoder().decode(Evidence.self,from:Data(contentsOf:receipt))
        XCTAssertNotEqual(getpid(),proof.process)
        XCTAssertEqual(desk.book.selected,proof.id)
        XCTAssertEqual(desk.book.local?.changed,proof.changed)
        XCTAssertEqual(desk.book.activePage?.id,proof.page)
        XCTAssertEqual(desk.book.title,title)
        XCTAssertEqual(desk.book.text,revised)
        XCTAssertEqual(desk.book.selection,selection)
        XCTAssertTrue(desk.stored)
    }

    @MainActor func testWriteAndRecover() async throws {
        let desk = try await guest()
        desk.new()
        desk.setWriting(false)
        let id = try XCTUnwrap(desk.book.selected)
        desk.edit(title:title,text:first)
        desk.remember(selection,of:id)
        let old = try files.read(nil)
        XCTAssertTrue(desk.stored)
        XCTAssertEqual(old.text,first)
        try refuseWrites {
            desk.edit(text:revised)
            XCTAssertFalse(desk.stored)
            XCTAssertEqual(desk.status,"Unsaved on this device")
            XCTAssertEqual(desk.book.text,revised)
            desk.new()
            XCTAssertEqual(desk.book.selected,id)
            let durable = try files.read(nil)
            XCTAssertEqual(durable.text,first)
            XCTAssertEqual(durable.local?.changed,old.local?.changed)
            XCTAssertEqual(durable.selection,selection)
        }
        XCTAssertTrue(desk.store())
        XCTAssertEqual(try files.read(nil).text,revised)
        XCTAssertEqual(try files.read(nil).selection,selection)
        try record(desk)
    }

    @MainActor func testReopenAndRecoverDrawing() async throws {
        let desk = try await guest()
        try confirm(desk)
        let note = try XCTUnwrap(desk.book.selected)
        var sheet = InkPage()
        sheet.paper = .grid
        let points = (1...4).map { index in
            PKStrokePoint(location:CGPoint(x:index*64,y:index*82),timeOffset:Double(index)/10,
                          size:CGSize(width:4,height:4),opacity:1,force:0.6,azimuth:0,altitude:1)
        }
        let path = PKStrokePath(controlPoints:points,creationDate:Date())
        let stroke = PKStroke(ink:PKInk(.pen,color:.black),path:path)
        sheet.drawing = PKDrawing(strokes:[stroke]).dataRepresentation()
        desk.setWriting(true)
        try refuseWrites {
            desk.putPage(sheet,in:note)
            XCTAssertFalse(desk.stored)
            XCTAssertEqual(desk.book.activePage?.drawing,sheet.drawing)
            XCTAssertNil(try files.read(nil).activePage)
        }
        XCTAssertTrue(desk.store())
        let durable = try files.read(nil)
        XCTAssertEqual(durable.activePage?.drawing,sheet.drawing)
        for _ in 0..<80 {
            if desk.book.activePage?.preview.isEmpty == false { break }
            try await Task.sleep(for:.milliseconds(100))
        }
        let reopened = try files.read(nil)
        let page = try XCTUnwrap(reopened.activePage)
        XCTAssertEqual(page.id,sheet.id)
        XCTAssertEqual(try PKDrawing(data:page.drawing).strokes.count,1)
        XCTAssertNotNil(UIImage(data:page.preview))
        XCTAssertTrue(desk.stored)
        try record(desk)
    }

    @MainActor func testColdDrawing() async throws {
        let desk = try await guest()
        try confirm(desk)
        XCTAssertTrue(desk.writing)
        let page = try XCTUnwrap(desk.book.activePage)
        XCTAssertEqual(page.paper,.grid)
        XCTAssertEqual(try PKDrawing(data:page.drawing).strokes.count,1)
        XCTAssertEqual(UIImage(data:page.preview)?.size,CGSize(width:1152,height:1536))
        let metadata = try files.directory.resourceValues(forKeys:[.isExcludedFromBackupKey])
        XCTAssertEqual(metadata.isExcludedFromBackup,true)
        let path = files.directory.appending(path:"local.json").path
        let attrs = try FileManager.default.attributesOfItem(atPath:path)
        XCTAssertEqual(attrs[.protectionKey] as? FileProtectionType,.complete)
        let heading=SectionBlock.block("text",text:"Survey results").setting("style",.string("heading"))
        let question=try XCTUnwrap(heading.anchoring(SectionBlock.block("annotation",text:"Which sample?")
            .setting("style",.string("question")),selection:Selection(start:0,length:6),revision:1))
        let table=SectionBlock.block("table").setting("rows",.list([.strings(["Tide","Height"]),.strings(["Low","47"])]))
        let label=SectionBlock.block("sticker",text:"North bank").setting("page",.string(page.id))
            .setting("x",.int(80)).setting("y",.int(150)).setting("width",.int(300)).setting("height",.int(70))
        let mixed=desk.book.sections+[heading,question,table,label]
        desk.setDocument(true)
        try refuseWrites {
            desk.documentChange(mixed,command:"insert")
            XCTAssertFalse(desk.stored)
            XCTAssertEqual(desk.book.sections,mixed)
            XCTAssertEqual(try files.read(nil).sections.count,1)
        }
        XCTAssertTrue(desk.store())
        desk.rememberSection(heading.key,selection:Selection(start:0,length:6))
        try record(desk)
    }

    @MainActor func testColdDocument() async throws {
        let desk=try await guest()
        try confirm(desk)
        XCTAssertTrue(desk.editingDocument)
        XCTAssertFalse(desk.writing)
        let id=try XCTUnwrap(desk.book.selected)
        let page=try XCTUnwrap(desk.book.activePage)
        let blocks=desk.book.sections
        XCTAssertEqual(blocks.count,5)
        guard blocks.count==5 else {return}
        XCTAssertEqual(blocks[1].style,"heading")
        XCTAssertEqual(blocks[2]["block"],blocks[1]["id"])
        XCTAssertEqual(blocks[2]["excerpt"],.string("Survey"))
        XCTAssertEqual(blocks[3].rows,[["Tide","Height"],["Low","47"]])
        XCTAssertEqual(blocks.labels(on:page.id).map(\.bodyText),["North bank"])
        XCTAssertEqual(desk.book.documentCursor?[id],SectionCursor(block:blocks[1].key,selection:Selection(start:0,length:6)))
        XCTAssertEqual(try PKDrawing(data:page.drawing).strokes.count,1)
        desk.documentChange(try XCTUnwrap(desk.book.local?.undo?.last),command:"undo")
        XCTAssertEqual(desk.book.sections.count,1)
        desk.documentChange(try XCTUnwrap(desk.book.local?.redo?.last),command:"redo")
        XCTAssertEqual(try files.read(nil).sections,blocks)
        XCTAssertEqual(desk.book.activePage?.drawing,page.drawing)
        let session=standIn
        let user=Account(version:1,owner:session.owner,name:"QA",device:newID(),identity:"development",
            cursor:"qa.0",devices:[],spaces:[],notes:[],reviews:[],worker:Worker(status:"disabled",checkedAt:nil))
        var local=Notebook(account:user)
        try files.write(local,session:session)
        let proposal=Contribution(owner:user.owner,device:user.device,space:newID(),note:newID(),block:newID(),
            access:["invitation":.string(newID()),"version":.int(2)],base:3,text:"I counted twice at noon.")
        local.proposals=[proposal]
        try refuseWrites {XCTAssertThrowsError(try files.write(local,session:session))}
        XCTAssertNil(try files.read(session).proposals)
        try files.write(local,session:session)
        try record(desk)
    }

    // Only exercises a separate QA file. No session is installed in the keychain.
    private var standIn:Session {Session(owner:"sample-member",origin:"https://qa.carry.invalid",token:"")}

    @MainActor func testColdProposal() async throws {
        let desk=try await guest()
        try confirm(desk)
        var value=try files.read(standIn)
        XCTAssertTrue(value.account?.notes.isEmpty==true)
        let edit=try XCTUnwrap(value.proposals?.first)
        XCTAssertTrue(edit.belongs(value.account))
        XCTAssertFalse(edit.belongs(desk.account))
        XCTAssertEqual(edit.text,"I counted twice at noon.")
        XCTAssertEqual(edit.request.command?["base"],.int(3))
        XCTAssertEqual(edit.request.command?["access"]?.object["version"],.int(2))
        XCTAssertEqual(edit.request.operation,edit.id)
        XCTAssertNil(try files.read(nil).proposals)
        let second=Session(owner:"sample-second",origin:standIn.origin,token:"")
        XCTAssertNil(try files.read(second).proposals)
        XCTAssertThrowsError(try files.write(value,session:second))
        XCTAssertEqual(try files.entry(),.local)
        value.proposals=nil
        try files.write(value,session:standIn)
        XCTAssertNil(try files.read(standIn).proposals)
        let user=try XCTUnwrap(value.account)
        let drawing=try XCTUnwrap(desk.book.activePage)
        let ink=QueuedClip(account:user,title:"Tide diagram",origin:"drawing",
            body:CaptureBody(kind:"ink",text:"Compare at noon",sheet:drawing),space:nil)
        let raw=Data("River,Count\nReed,40\n".utf8)
        let sheet=QueuedClip(account:user,title:"Tide measures",origin:"picked",
            body:CaptureBody(kind:"file",text:"Fieldwork",original:.init(name:"Counts.csv",bytes:raw.count,data:raw,sha256:raw.sha256)),space:nil)
        value.localCaptures=[ink,sheet]
        try refuseWrites {XCTAssertThrowsError(try files.write(value,session:standIn))}
        XCTAssertTrue(try files.read(standIn).clips.isEmpty)
        try files.write(value,session:standIn)
        try record(desk)
    }

    @MainActor func testColdCaptures() async throws {
        let desk=try await guest()
        try confirm(desk)
        var value=try files.read(standIn)
        let account=try XCTUnwrap(value.account)
        XCTAssertEqual(value.clips.count,2)
        let ink=try XCTUnwrap(value.retryableClip)
        let page=try XCTUnwrap(ink.call.command?.body?.sheet)
        XCTAssertEqual(page.drawing,desk.book.activePage?.drawing)
        XCTAssertEqual(try PKDrawing(data:page.drawing).strokes.count,1)
        XCTAssertEqual(UIImage(data:page.preview)?.size,CGSize(width:1152,height:1536))
        let source=try XCTUnwrap(value.clips.last?.call.command?.body?.original)
        XCTAssertEqual(source.data,Data("River,Count\nReed,40\n".utf8))
        XCTAssertEqual(source.sha256,source.data.sha256)
        XCTAssertTrue(try files.read(nil).clips.isEmpty)
        let other=Session(owner:"sample-second",origin:standIn.origin,token:"")
        XCTAssertTrue(try files.read(other).clips.isEmpty)
        XCTAssertThrowsError(try files.write(value,session:other))
        var reply=Reply(data:account,receipt:Receipt(operation:try XCTUnwrap(ink.call.operation),note:nil,review:nil,revision:nil,clip:newID()))
        XCTAssertThrowsError(try value.acceptClip(ink,reply:reply))
        XCTAssertEqual(value.clips.count,2)
        reply.receipt?.clip=ink.id
        try value.acceptClip(ink,reply:reply)
        XCTAssertEqual(value.clips.count,1)
        XCTAssertEqual(value.retryableClip?.call.command?.body?.original?.data,source.data)
        value.localCaptures=nil
        try files.write(value,session:standIn)
        XCTAssertTrue(try files.read(standIn).clips.isEmpty)
        XCTAssertEqual(try files.entry(),.local)
        // Write only generated examples in Carry QA's backup-excluded container.
        let folder=files.directory.appending(path:"Portable QA",directoryHint:.isDirectory)
        try FileManager.default.createDirectory(at:folder,withIntermediateDirectories:true)
        for name in ["clean.pdf","annotated.pdf","editable.zip"] {
            let output=PortableDocument(try example(name))
            try output.data.write(to:folder.appending(path:name),options:[.atomic,.completeFileProtection])
        }
        try record(desk)
    }

    private func example(_ name:String) throws -> Data {
        let url=try XCTUnwrap(Bundle(for:DeviceStorageTests.self).url(forResource:name,withExtension:nil))
        return try Data(contentsOf:url)
    }

    @MainActor func testColdPortableCopies() async throws {
        let desk=try await guest()
        try confirm(desk)
        let folder=files.directory.appending(path:"Portable QA",directoryHint:.isDirectory)
        let chosen=try SelectedFiles.read([folder],folder:true)
        XCTAssertEqual(chosen.files.map(\.path),["annotated.pdf","clean.pdf","editable.zip"])
        XCTAssertEqual(chosen.skipped,0)
        for file in chosen.files {
            let bytes=try chosen.data(for:file)
            let original=try example(file.path)
            XCTAssertEqual(file.bytes,original.count)
            XCTAssertEqual(file.digest,original.sha256)
            XCTAssertEqual(bytes,original)
            let location=folder.appending(path:file.path)
            let attributes=try FileManager.default.attributesOfItem(atPath:location.path)
            XCTAssertEqual(attributes[.protectionKey] as? FileProtectionType,.complete)
            if file.path.hasSuffix(".pdf") {
                let pdf=try XCTUnwrap(PDFDocument(data:bytes))
                XCTAssertGreaterThanOrEqual(pdf.pageCount,5)
                let text=try XCTUnwrap(pdf.string)
                for word in ["Café","Αθήνα","東京","Україна","Sample 084","Readings.csv"] {
                    XCTAssertTrue(text.contains(word),"Reader lost \(word)")
                }
                XCTAssertEqual(text.contains("PRIVATE_COMMENT"),file.path=="annotated.pdf")
                for word in ["PRIVATE_FILE","PRIVATE_AUTHOR","UNACCEPTED_DRAFT"] {
                    XCTAssertFalse(text.contains(word))
                }
                let first=try XCTUnwrap(pdf.page(at:0))
                XCTAssertGreaterThan(first.thumbnail(of:CGSize(width:220,height:300),for:.mediaBox).size.width,0)
            } else {
                let single=try SelectedFiles.read([location],folder:false)
                XCTAssertEqual(try single.data(for:file),original)
                var changed=original
                changed[0] ^= 1
                try changed.write(to:location,options:[.atomic,.completeFileProtection])
                let replacement=try SelectedFiles.read([location],folder:false)
                XCTAssertThrowsError(try replacement.data(for:file))
                XCTAssertEqual(try single.data(for:file),original)
            }
            try FileManager.default.removeItem(at:location)
        }
        XCTAssertTrue(try FileManager.default.contentsOfDirectory(atPath:folder.path).isEmpty)
        XCTAssertTrue(try files.read(nil).clips.isEmpty)
        XCTAssertEqual(try files.entry(),.local)
    }
}
