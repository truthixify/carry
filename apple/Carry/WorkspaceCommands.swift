import SwiftUI

private struct DeskFocus:FocusedValueKey {typealias Value=Desk}
extension FocusedValues {
    var currentDesk:Desk? {
        get {self[DeskFocus.self]}
        set {self[DeskFocus.self]=newValue}
    }
}

struct WorkspaceCommands:Commands {
    @FocusedValue(\.currentDesk) private var desk
    var body:some Commands {
        CommandGroup(replacing:.newItem) {
            if let desk {
                Button("New note") {desk.new(in:desk.showLibrary ? desk.libraryProject:desk.space)}.keyboardShortcut(WorkspaceKey.newNote.binding).disabled(!desk.stored)
            }
        }
        CommandMenu("Workspace") {
            if let desk {
                Button("My Notes") {desk.browseNotes()}
                Button("Keyboard shortcuts"){desk.panel = .shortcuts}.keyboardShortcut(WorkspaceKey.guide.binding)
                Button("Calendar"){desk.panel = .calendar}.keyboardShortcut(WorkspaceKey.calendar.binding)
                Button("Focus"){desk.showFocus()}.keyboardShortcut(WorkspaceKey.focus.binding)
                Button(desk.account==nil ? "Find on this device":"Search workspace") {desk.panel = .search}
                    .keyboardShortcut(WorkspaceKey.search.binding)
                Button("Files, camera & voice") {desk.panel = .intake}
                    .keyboardShortcut(WorkspaceKey.capture.binding)
                Button("Focus note"){desk.focusDraft()}
                    .keyboardShortcut(WorkspaceKey.note.binding).disabled(!desk.book.canEdit || !desk.stored)
                Button("Focus reference") {
                    desk.referenceSearch=true
                    desk.showSource()
                }.keyboardShortcut(WorkspaceKey.reference.binding).disabled(desk.book.studyScope==nil)
                if UIDevice.current.userInterfaceIdiom == .pad {
                    Button("Note inspector") {desk.toggleInspector()}
                        .keyboardShortcut(WorkspaceKey.inspector.binding)
                        .disabled(!desk.stored || desk.book.studyScope==nil || desk.book.selected==nil ||
                                  desk.writing || desk.editingDocument || desk.showLibrary)
                }
                Button("Note details") {desk.panel = .filing}
                    .keyboardShortcut(WorkspaceKey.details.binding)
                    .disabled(desk.book.current==nil || desk.book.local != nil)
                Button("Review & alerts") {
                    if desk.session==nil {desk.panel = .localReview} else {desk.inbox()}
                }.keyboardShortcut(WorkspaceKey.review.binding)
            }
        }
    }
}

struct EditorFocusRequest:Equatable {
    let owner, note:String
    let device:String?
    init?(_ book:Notebook) {
        guard let id=book.selected,book.canEdit else {return nil}
        owner=book.owner
        note=id
        device=book.account?.device
    }
}

extension Desk {
    func focusDraft() {
        guard !busy,!locked,stored,!signingInHere,session?.expired != true,panel==nil || panel == .study,
              let request=EditorFocusRequest(book) else {return}
        if writing {setWriting(false)}
        if editingDocument {setDocument(false)}
        showLibrary=false
        referenceSearch=false
        pendingEditorFocus=request
        // Wait for the system sheet to finish dismissing before asking for
        // the keyboard. Otherwise UIKit returns focus to its search field.
        if panel == .study {panel=nil}
        else {DispatchQueue.main.async {self.finishEditorFocus()}}
    }
    func finishEditorFocus() {
        guard let request=pendingEditorFocus else {return}
        guard panel==nil,!locked,!signingInHere,session?.expired != true,
              request==EditorFocusRequest(book),!writing,!editingDocument else {
            pendingEditorFocus=nil
            return
        }
        guard let view=draftEditor,view.window != nil else {return}
        pendingEditorFocus=nil
        view.becomeFirstResponder()
    }
}
