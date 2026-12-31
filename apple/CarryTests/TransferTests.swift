import XCTest
import UniformTypeIdentifiers
@testable import Carry

final class TransferTests:XCTestCase {
    func testFolderKeepsDistinctNamesAndSkipsHiddenOrLinkedFiles() throws {
        let manager=FileManager.default
        let root=manager.temporaryDirectory.appendingPathComponent(newID(),isDirectory:true)
        defer {try? manager.removeItem(at:root)}
        for label in ["Streams/A","Rivers","Private/.hidden"] {
            let folder=root.appendingPathComponent(label)
            try manager.createDirectory(at:folder,withIntermediateDirectories:true)
            try Data(label.utf8).write(to:folder.appendingPathComponent("Notes.md"))
        }
        try manager.createSymbolicLink(at:root.appendingPathComponent("Alias"),withDestinationURL:root.appendingPathComponent("Streams/A"))
        let files=try SelectedFiles.read([root],folder:true)
        XCTAssertEqual(files.files.map(\.path),["Rivers/Notes.md","Streams/A/Notes.md"])
        XCTAssertEqual(files.skipped,2)
        XCTAssertEqual(try files.data(for:files.files[0]),Data("Rivers".utf8))
        let mismatch=TransferFile(path:"Rivers/Notes.md",bytes:6,digest:Data("Change".utf8).sha256)
        XCTAssertThrowsError(try files.data(for:mismatch))
        XCTAssertThrowsError(try SelectedFiles.read([root.appendingPathComponent("Rivers/Notes.md"),
                                                     root.appendingPathComponent("Streams/A/Notes.md")],folder:false))
        let start=TransferCall(owner:newID(),command:.init(kind:"start",transfer:newID(),title:"Survey",conflict:"rename",files:files.files))
        let json=try JSONSerialization.jsonObject(with:JSONEncoder().encode(start)) as! [String:Any]
        let command=json["command"] as! [String:Any]
        let items=command["files"] as! [[String:Any]]
        XCTAssertNil(items.first?["received"])
        XCTAssertEqual(items.first?["digest"] as? String,Data("Rivers".utf8).sha256)
        XCTAssertNil(json["operation"])
    }
    func testPackageSupportsLargerZIPButRefusesOversizeLooseFiles() throws {
        let manager=FileManager.default
        let zip=manager.temporaryDirectory.appendingPathComponent(newID()+".zip")
        let big=manager.temporaryDirectory.appendingPathComponent(newID()+".txt")
        defer {try? manager.removeItem(at:zip);try? manager.removeItem(at:big)}
        let payload=Data(repeating:68,count:8*1024*1024+1)
        try payload.write(to:big)
        try manager.copyItem(at:big,to:zip)
        XCTAssertThrowsError(try SelectedFiles.read([big],folder:false))
        let copy=try SelectedFiles.read([zip],folder:false)
        XCTAssertEqual(copy.bytes,payload.count)
        XCTAssertEqual(copy.files[0].digest,payload.sha256)
        let doc=PortableDocument(try copy.data(for:copy.files[0]))
        XCTAssertEqual(doc.data,payload)
        XCTAssertEqual(PortableDocument.readableContentTypes,[.pdf,.zip])
    }
    func testConfirmationUsesTransferIdentityAsDurableOperation() throws {
        let id=newID()
        let data=Data("""
        {"portable":{"transfer":{"id":"\(id)","kind":"import","title":"River","expires":1234,
        "bytes":10,"received":10,"proof":"sample","report":{"entries":[],"warnings":[],"omissions":[],
        "notes":1,"versions":2,"files":0,"folders":0,"tasks":0,"pages":0,"tables":1,"annotations":0,"citations":1,"links":2}}}}
        """.utf8)
        let t=try XCTUnwrap(try JSONDecoder().decode(Reply.self,from:data).portable?.transfer)
        XCTAssertTrue(t.ready)
        XCTAssertEqual(t.report?.totals,"1 note · 2 versions · 1 citation · 1 table · 2 links")
        let call=TransferCall.confirm(t,owner:newID())
        XCTAssertEqual(call.operation,call.transfer)
        XCTAssertEqual(call.operation,id)
        XCTAssertNil(call.command)
        XCTAssertEqual(call.action,"importProject")
    }
}
