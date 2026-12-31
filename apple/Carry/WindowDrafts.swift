import SwiftUI

// A comparison is temporary. Only show the same paragraph of the same
// active project to a still-authorized enrollment on this device.
struct WindowPassage:Equatable {
    let owner,device,space,note,block:String
    let title,text:String
    let selection:Selection
    let revision:Int
    let operation:String?
    let pending:Bool
    let expires:Int64

    init?(_ book:Notebook,at now:Date=Date()) {
        guard let account=book.account,let until=account.offlineUntil,until>now.alertMS,
              let current=book.current,let paragraph=current.textBlock(),
              account.spaces.contains(where:{$0.id==current.space}),
              account.library?.closed.contains(where:{
                  $0.note==current.id || ($0.space==current.space && $0.note==nil)
              }) != true else {return nil}
        let draft=book.local
        if let write=draft?.write {
            guard write.owner==account.owner,write.space==current.space,write.note==current.id,
                  write.block==paragraph.id else {return nil}
        }
        owner=account.owner;device=account.device
        space=current.space;note=current.id;block=paragraph.id
        title=book.title;text=book.text
        revision=draft?.write.base ?? current.revision
        operation=draft?.write.operation
        pending=draft?.pending != nil
        selection=book.selection
        expires=until
    }

    func belongs(to other:WindowPassage)->Bool {
        owner==other.owner && device==other.device && space==other.space &&
        note==other.note && block==other.block
    }

    var selectedText:String? {
        let ns=selection.range(in:text)
        guard ns.location==selection.start,ns.length==selection.length,ns.length>0,
              (text as NSString).rangeOfComposedCharacterSequences(for:ns)==ns,
              let range=Range(ns,in:text) else {return nil}
        return String(text[range])
    }

    // Never apply another window's offset to changed text. A unique verbatim
    // selection is safe to follow even when the paragraphs differ around it.
    func matchingSelection(from other:WindowPassage)->Selection? {
        guard belongs(to:other),let phrase=other.selectedText else {return nil}
        if text.utf16.elementsEqual(other.text.utf16) {return other.selection}
        guard !phrase.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty else {return nil}
        let body=text as NSString
        let found=body.range(of:phrase,options:.literal)
        guard found.location != NSNotFound,found==body.range(of:phrase,options:[.literal,.backwards]),
              body.rangeOfComposedCharacterSequences(for:found)==found,
              Range(found,in:text) != nil else {return nil}
        return Selection(start:found.location,length:found.length)
    }
}

struct WindowComparison:Identifiable,Equatable {
    let id:WindowSlot
    let here,there:WindowPassage
}

extension Desk {
    func windowComparisons()throws->[WindowComparison] {
        guard !locked,stored,let session,!session.expired,let here=WindowPassage(book),
              session.owner==here.owner,try files.entry() == .account else {throw CarryIssue.unconfirmed}
        return try files.otherWindows(session).compactMap {slot in
            guard let sibling=try siblingBook(slot,session:session),let there=WindowPassage(sibling),
                  here.belongs(to:there) else {return nil}
            return WindowComparison(id:slot,here:here,there:there)
        }
    }

    func currentWindowComparison(_ pair:WindowComparison)->Bool {
        guard !busy,panel == .windowDrafts,let latest=try? windowComparisons() else {return false}
        return latest.contains(pair)
    }

    @discardableResult
    func followSelection(_ pair:WindowComparison)->Bool {
        guard !writing,!editingDocument,currentWindowComparison(pair),let match=pair.here.matchingSelection(from:pair.there),
              draftEditor?.markedTextRange==nil,let request=EditorFocusRequest(book),
              changeBook({$0.selections[pair.here.note]=match}) else {return false}
        if let view=draftEditor,view.text==book.text {
            view.selectedRange=match.range(in:view.text)
            view.scrollRangeToVisible(view.selectedRange)
        }
        showLibrary=false
        pendingEditorFocus=request
        panel=nil
        return true
    }
}

struct CompareWindowDrafts:View {
    @Bindable var desk:Desk
    @Environment(\.supportsMultipleWindows) private var multiple
    @Environment(\.openWindow) private var open
    @Environment(\.scenePhase) private var phase
    @State private var pairs:[WindowComparison]=[]
    @State private var selected:WindowSlot?
    @State private var changed=false
    @State private var unavailable=false
    private var pair:WindowComparison? {pairs.first{$0.id==selected} ?? pairs.first}
    private var deadline:Int64? {
        let own=[desk.session?.expiresAt,desk.account?.offlineUntil].compactMap{$0}
        return (own+pairs.map{$0.there.expires}).min()
    }

    var body:some View {
        Form {
            if phase == .active,!desk.locked,let pair,valid(pair) {
                if pairs.count>1 {
                    Picker("Other window",selection:Binding(get:{pair.id},set:{selected=$0})){
                        ForEach(pairs) {item in Text(verbatim:item.id.label).tag(item.id)}
                    }
                }
                Section("This window") {reading(pair.here)}
                Section {
                    reading(pair.there)
                } header:{Text(verbatim:pair.id.label)}
                Section {
                    if pair.here.matchingSelection(from:pair.there) != nil {
                        Button("Select the same words here") {
                            if !desk.followSelection(pair) {stale()}
                        }.disabled(desk.busy || !desk.stored)
                    } else if pair.there.selectedText != nil {
                        Text("The selected words are missing or repeated in this draft.")
                    }
                    if multiple {
                        Button("View other window",systemImage:"macwindow"){
                            guard desk.currentWindowComparison(pair) else {stale();return}
                            desk.panel=nil
                            open(value:pair.id)
                        }.disabled(desk.busy)
                    }
                } footer:{
                    Text("Only the first paragraph is shown. Each window keeps its own edits. Save in each window to review conflicting versions.")
                }
            } else if unavailable {
                Text("Reopen the note and check access to the other window.")
            } else if phase == .active {
                Text("No other window is on this paragraph.")
            }
            if changed {Text("The other window changed. Review both paragraphs again.")}
            Button("Refresh comparison",systemImage:"arrow.clockwise"){load()}.disabled(desk.busy)
        }
        .onChange(of:phase,initial:true){
            if phase == .active {load()} else {pairs=[]}
        }
        .onChange(of:desk.book.selected){load()}
        .task(id:deadline){
            guard let deadline else {return}
            let delay=deadline.asDate.timeIntervalSinceNow
            if delay>0 {do {try await Task.sleep(for:.seconds(delay))}catch{return}}
            if !Task.isCancelled {pairs=[];unavailable=true}
        }
        .accessibilityHidden(phase != .active || desk.locked)
    }

    private func valid(_ row:WindowComparison)->Bool {
        desk.session?.expired==false && desk.session?.owner==row.here.owner &&
        WindowPassage(desk.book)==row.here && row.there.expires>Date().alertMS
    }
    private func load() {
        changed=false
        guard phase == .active,let next=try? desk.windowComparisons() else {pairs=[];unavailable=true;return}
        pairs=next
        unavailable=false
    }
    private func stale() {load();changed=true}

    @ViewBuilder private func reading(_ passage:WindowPassage)->some View {
        Text(verbatim:passage.title.noteTitle).font(.headline)
        HStack {
            if passage.pending {Label("Waiting to sync",systemImage:"clock")}
            else if passage.operation != nil {Label("On this device",systemImage:"internaldrive")}
            else {Label("Saved",systemImage:"checkmark.circle")}
            Spacer()
            Text("Revision \(passage.revision)")
        }.font(.caption).foregroundStyle(.secondary)
        if passage.text.isEmpty {Text("Empty paragraph").italic()}
        else {Text(verbatim:passage.text).textSelection(.enabled)}
        if let phrase=passage.selectedText {
            Label {Text(verbatim:phrase).font(.callout)} icon:{Image(systemName:"text.cursor")}
                .foregroundStyle(Color.pine)
                .accessibilityLabel(Text("Selected words") + Text(" ") + Text(verbatim:phrase))
        }
    }
}
