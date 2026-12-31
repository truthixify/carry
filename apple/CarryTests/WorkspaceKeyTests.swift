import SwiftUI
import XCTest
@testable import Carry

final class WorkspaceKeyTests:XCTestCase {
    func testVisibleCommandsHaveDistinctKeysAndSpokenNames() {
        let commands=WorkspaceKey.allCases
        XCTAssertEqual(Set(commands.map(\.symbols)).count,commands.count)
        let physicalKeys=commands.map{String($0.binding.key.character)+String($0.binding.modifiers.rawValue)}
        XCTAssertEqual(Set(physicalKeys).count,commands.count)
        XCTAssertEqual(WorkspaceKey.calendar.symbols,"⌥⌘K")
        XCTAssertEqual(WorkspaceKey.quote.symbols,"⇧⌘K")
        XCTAssertEqual(WorkspaceKey.inspector.symbols,"⌥⌘J")
        XCTAssertEqual(WorkspaceKey.start.symbols,"⇧⌘T")
        XCTAssertEqual(WorkspaceKey.start.spoken(using:{$0}),"Shift + Command + T")
        XCTAssertEqual(WorkspaceKey.split.spoken(using:{$0}),"Command + Return")
        XCTAssertEqual(WorkspaceKey.guide.spoken(using:{$0}),"Command + Slash")
        XCTAssertTrue(commands.allSatisfy{$0.binding.modifiers.contains(.command)})
    }
    func testDeferredKeyboardFocusBelongsToTheOriginalNoteAndDevice() throws {
        var guest=Notebook()
        XCTAssertNil(EditorFocusRequest(guest))
        guest.add()
        let ticket=try XCTUnwrap(EditorFocusRequest(guest))
        guest.edit(text:"Left side")
        XCTAssertEqual(ticket,EditorFocusRequest(guest))
        guest.add()
        XCTAssertNotEqual(ticket,EditorFocusRequest(guest))
        let owner=newID()
        func note(_ device:String)->Notebook {
            let space=newID()
            let note=Note(id:ticket.note,space:space,title:"River",blocks:[.block("text",text:"Current")],
                          revision:1,updatedAt:1,updatedBy:"iPad",device:device)
            let account=Account(version:1,owner:owner,name:"Reader",device:device,identity:"development",cursor:"x",
                                devices:[],spaces:[Space(id:space,title:"River")],notes:[note],reviews:[],
                                worker:Worker(status:"disabled",checkedAt:nil))
            return Notebook(account:account,selected:note.id)
        }
        let project=try XCTUnwrap(EditorFocusRequest(note(newID())))
        XCTAssertNotEqual(ticket,project)
        XCTAssertNotEqual(project,EditorFocusRequest(note(newID())))
    }
}
