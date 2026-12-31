import XCTest
import UIKit
@testable import Carry

final class SourceFileTests:XCTestCase {
    func testImportAndRetrieveExactBytes() throws {
        let url=FileManager.default.temporaryDirectory.appendingPathComponent(newID()+".csv")
        defer {try? FileManager.default.removeItem(at:url)}
        let payload=Data("Place,Total\r\n\"North, east\",40\r\n".utf8)
        try payload.write(to:url)
        let draft=try PickedSource.read(url)
        let request=draft.call(owner:newID(),space:newID(),previous:nil,encoding:"auto")
        XCTAssertEqual(request.data,payload.base64EncodedString())
        XCTAssertEqual(request.bytes,payload.count)
        XCTAssertEqual(request.name,url.lastPathComponent)
        let item=FileInfo(file:request.file,space:request.space,name:draft.name,revision:"12",mime:"text/csv",
                          digest:payload.sha256,provider:"local",kind:"csv",searchable:"All rows",
                          bytes:payload.count,capturedAt:1,preview:false)
        var result=FileViewData(meta:item,versions:[item],data:request.data)
        XCTAssertEqual(result.original,payload)
        result.data=Data(repeating:0,count:payload.count).base64EncodedString()
        XCTAssertNil(result.original)
        let next=draft.call(owner:request.owner!,space:request.space,previous:item,encoding:"utf-8")
        XCTAssertEqual(next.previous,"12")
        XCTAssertEqual(next.file,item.file)
        XCTAssertEqual(next.operation,request.operation)
    }

    func testPickerRejectsUnsupportedEmptyAndOversize() throws {
        let tmp=FileManager.default.temporaryDirectory
        XCTAssertThrowsError(try PickedSource.read(tmp.appendingPathComponent(newID()+".exe")))
        let url=tmp.appendingPathComponent(newID()+".txt")
        defer {try? FileManager.default.removeItem(at:url)}
        try Data().write(to:url)
        XCTAssertThrowsError(try PickedSource.read(url))
        let f=try FileHandle(forWritingTo:url)
        try f.truncate(atOffset:UInt64(PickedSource.limit+1))
        try f.close()
        XCTAssertThrowsError(try PickedSource.read(url))
    }

    @MainActor func testPlacedPhotoInPDFOnlyWithPreview() throws {
        var page=InkPage()
        page.preview=try XCTUnwrap(try page.render(scale:1).pngData())
        let photo:SectionBlock=["id":.string(newID()),"kind":.string("attachment"),"format":.string("carry-file-1"),
            "page":.string(page.id),"name":.string("bank.png"),"file":.string(newID()),"revision":.string("2"),
            "mime":.string("image/png"),"digest":.string("sample"),"x":.int(100),"y":.int(80),"width":.int(120),"height":.int(100)]
        XCTAssertEqual([photo].labels(on:page.id),[photo])
        XCTAssertTrue([photo].labels(on:newID()).isEmpty)
        var export=PaperExport(pages:[page],sections:[photo])
        XCTAssertThrowsError(try export.document())
        let ref=try XCTUnwrap(photo.photoLink)
        export.photos[ref.id]=UIGraphicsImageRenderer(size:CGSize(width:64,height:48)).pngData {context in
            UIColor.systemGreen.setFill()
            context.fill(CGRect(x:0,y:0,width:64,height:48))
        }
        XCTAssertTrue(try export.document().starts(with:Data("%PDF".utf8)))
    }
}
