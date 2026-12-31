import CryptoKit
import PencilKit
import XCTest
@testable import Carry

// Opt-in check for the isolated QA guest. Keep the drawing, preview, content
// and comparison digests on the iPad. Only aggregate counts leave the device.
extension DeviceStorageTests {
    private struct InkReceipt: Codable, Equatable {
        let process: Int32
        let digest: Data
    }

    private var inkProof: URL {
        URL.applicationSupportDirectory.appending(path:"qa-ink-check.json")
    }

    @MainActor private func inspectLocalInk() async throws -> InkReceipt {
        _ = try await guest()
        let store = DeviceStore()
        let notebook = try store.read(nil)
        guard UIDevice.current.userInterfaceIdiom == .pad, notebook.account == nil,
              notebook.owner == "guest", notebook.local?.pending == nil,
              let current = notebook.local, let page = notebook.activePage else {
            throw Failure.wrongHost
        }
        let drawing = try PKDrawing(data:page.drawing)
        guard !drawing.strokes.isEmpty else { throw Failure.wrongHost }
        XCTAssertTrue(UIImage(data:page.preview)?.size == CGSize(width:1152,height:1536))
        let strokes = drawing.strokes
        let moved = strokes.filter { !$0.transform.isIdentity }.count
        let marked = strokes.filter { $0.ink.inkType == .marker }.count
        let varied = strokes.filter { stroke in
            let force = stroke.path.map(\.force)
            return (force.max() ?? 0) - (force.min() ?? 0) > 0.05
        }.count
        // Change an in-memory copy only. The selected page in storage must never change.
        var copy = drawing
        copy.transform(using:CGAffineTransform(translationX:2,y:3))
        let recovered = try PKDrawing(data:copy.dataRepresentation())
        XCTAssertTrue(recovered.strokes.count == strokes.count)
        XCTAssertFalse(recovered == drawing)
        let persisted = try store.read(nil)
        XCTAssertTrue(persisted.activePage == page && persisted.local?.changed == current.changed)
        var checksum = SHA256()
        for value in [Data(current.id.utf8),Data(page.id.utf8),Data(page.stamp.utf8),page.drawing,page.preview] {
            checksum.update(data:value)
        }
        let untitled = notebook.text.isEmpty && notebook.title.isEmpty
        print("QA ink · strokes \(strokes.count) · transformed \(moved) · highlighted \(marked) · varying force \(varied) · no typed title or body \(untitled)")
        return InkReceipt(process:getpid(),digest:Data(checksum.finalize()))
    }

    @MainActor func testRecordLocalInk() async throws {
        let receipt = try await inspectLocalInk()
        try JSONEncoder().encode(receipt).write(to:inkProof,options:[.atomic,.completeFileProtection])
    }

    @MainActor func testReopenLocalInk() async throws {
        let latest = try await inspectLocalInk()
        let previous = try JSONDecoder().decode(InkReceipt.self,from:Data(contentsOf:inkProof))
        XCTAssertTrue(previous.process != latest.process)
        XCTAssertTrue(previous.digest == latest.digest)
        try FileManager.default.removeItem(at:inkProof)
    }
}
