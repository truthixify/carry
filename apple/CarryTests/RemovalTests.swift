import XCTest
@testable import Carry

final class RemovalTests:XCTestCase {
    let directory=FileManager.default.temporaryDirectory.appending(path:newID())
    var store:DeviceStore {DeviceStore(directory:directory)}
    let original=Session(owner:newID(),origin:Service.defaultOrigin,token:newID())
    let other=Session(owner:newID(),origin:Service.defaultOrigin,token:newID())
    override func tearDownWithError()throws {
        if FileManager.default.fileExists(atPath:directory.path){try FileManager.default.removeItem(at:directory)}
    }
    private func write(_ file:URL,_ value:String="Test")throws {
        try FileManager.default.createDirectory(at:file.deletingLastPathComponent(),withIntermediateDirectories:true)
        try Data(value.utf8).write(to:file)
    }
    private func exists(_ file:URL)->Bool {FileManager.default.fileExists(atPath:file.path)}
    private func paths(_ key:String)->[URL] {
        [key+".json",key+"-window-"+UUID().uuidString+".json","Inbox/"+key+"/Voice/original",
         "Inbox/"+key+"/Requests/take","Paper/Inbox/"+key+"/map","Readings/"+key+"/pages",
         "Shared/"+key+"/pending"].map{directory.appending(path:$0)}
    }
    func testClearRemovesOnlyConfirmedWorkspaceInAllWindowsAndStagingFolders()throws {
        let remove=paths(original.fileKey),keep=paths(other.fileKey) + paths("local") + paths("guest") +
            [directory.appending(path:original.fileKey+"-window-not-a-window.json"),
             directory.appending(path:original.fileKey+".json.bak")]
        let drop=ShareDrop(root:directory.appending(path:"Shared"))
        let grant=try drop.open(other.fileKey)
        for file in remove+keep {try write(file)}
        try store.rememberSignIn(PreviousSignIn(other))
        try store.remember(.local)
        let second=store.atWindow(UUID())
        let preserved=try XCTUnwrap(CarryRoute(owner:other.owner,space:newID(),kind:.note,id:newID()))
        try store.pendingRoute(CarryRoute(owner:original.owner,space:newID(),kind:.decision,id:newID()))
        try second.pendingRoute(preserved)
        for _ in 0..<2 {
            try store.clearRemovedWorkspace(original.fileKey,drop:drop)
            XCTAssertFalse(remove.contains(where:exists))
            XCTAssertTrue(keep.allSatisfy(exists))
            XCTAssertEqual(try store.entry(),.local)
            XCTAssertEqual(try store.lastSignIn()?.fileKey,other.fileKey)
            XCTAssertNil(try store.pendingRoute())
            XCTAssertEqual(try second.pendingRoute(),preserved)
            XCTAssertEqual(try drop.current(),grant)
        }
        try store.rememberSignIn(PreviousSignIn(original))
        _=try drop.open(original.fileKey)
        try store.clearRemovedWorkspace(original.fileKey,drop:drop)
        XCTAssertNil(try store.lastSignIn())
        XCTAssertThrowsError(try drop.current())
    }

    func testInvalidKeyAndRedirectedFolderCannotDeleteAnotherAccount()throws {
        let manager=FileManager.default
        let copy=directory.appending(path:"Elsewhere").appending(path:original.fileKey).appending(path:"keep")
        try write(copy)
        for key in ["local","guest","../Elsewhere","",String(repeating:"a",count:63),String(repeating:"f",count:64)+"/"] {
            XCTAssertThrowsError(try store.clearRemovedWorkspace(key))
        }
        try manager.createSymbolicLink(at:directory.appending(path:"Readings"),withDestinationURL:directory.appending(path:"Elsewhere"))
        XCTAssertThrowsError(try store.clearRemovedWorkspace(original.fileKey))
        XCTAssertTrue(exists(copy))
    }

    @MainActor func testSavedProofIsSeparateFromAReferenceAndCannotReopenTheNotebook()throws {
        let request=RemovalTicket(original,reference:newID())
        let device=RemovalTicket(original),next=RemovalTicket(other)
        XCTAssertNil(device.reference)
        XCTAssertNil(request.check)
        XCTAssertEqual(device.check?.count,43)
        XCTAssertNotEqual(device.check,next.check)
        try store.record(request)
        try store.record(next)
        try store.record(device)
        let data=try Data(contentsOf:directory.appending(path:"removal-requests.json"))
        for value in [original.owner,original.token,other.owner,other.token] {
            XCTAssertNil(data.range(of:Data(value.utf8)))
        }
        let saved=try store.removals()
        XCTAssertEqual(saved.map(\.id),[request.id,next.id,device.id])
        try store.record(device,forget:true)
        XCTAssertEqual(try store.removals().map(\.id),[request.id,next.id])
        XCTAssertThrowsError(try store.record(RemovalTicket(other,reference:request.reference)))
        let old=Session(owner:original.owner,origin:"https://another.example.org",token:newID())
        XCTAssertThrowsError(try store.record(RemovalTicket(old,reference:newID())))
        XCTAssertThrowsError(try store.record(RemovalTicket(original,reference:"../invalid")))
        XCTAssertNil(try store.entry())
    }

    func testPrivateLookupAcceptsOnlyACompleteV4Receipt()throws {
        let reference=newID()
        XCTAssertEqual(DeletionReference("  "+reference.uppercased()+"\n")?.value,reference)
        for bad in ["",reference+"x",String(reference.dropLast()),"00000000-0000-0000-0000-000000000000",
                    "00000000-0000-4000-7000-000000000000","https://example.org/"+reference] {
            XCTAssertNil(DeletionReference(bad))
        }
    }
    func testReceiptRequiresActualWorkspaceConfirmationAndUniqueStates() {
        var receipt=RemovalReceipt(removedAt:10,expires:20,workerReview:true,providerReview:true,backupReview:true)
        XCTAssertTrue(receipt.confirmed)
        XCTAssertEqual(receipt.items.map(\.part),["workspace","provider","workers","backups"])
        receipt.steps=[.init(part:"workspace",state:"waiting",updated:12,reviewBy:15)]
        XCTAssertFalse(receipt.confirmed)
        let item=RemovalReceipt.Step(part:"workspace",state:"removed",updated:12,reviewBy:15)
        receipt.steps=[item,item]
        XCTAssertFalse(receipt.confirmed)
        receipt.steps=[item]
        XCTAssertTrue(receipt.confirmed)
        XCTAssertEqual(receipt.items.map(\.part),["workspace","provider","workers","backups"])
        let problem=RemovalReceipt.Step(part:"provider",state:"retry",updated:17,reviewBy:19)
        receipt.steps=[item,problem]
        XCTAssertEqual(receipt.items.filter{$0.part=="provider"},[problem])
    }
}
