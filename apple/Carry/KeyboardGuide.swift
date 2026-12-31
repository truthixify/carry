import SwiftUI

// The guide and the controls use the same definitions. In particular, the
// passage command must remain distinct from Calendar in a two-pane window.
enum WorkspaceKey:String,CaseIterable,Identifiable {
    case guide="Keyboard shortcuts"
    case newNote="New note",search="Search",capture="Files, camera & voice",review="Review & alerts"
    case calendar="Calendar",focus="Focus",start="Start focus"
    case note="Focus note",reference="Focus reference",details="Note details"
    case inspector="Note inspector"
    case write="Write",save="Save to workspace",split="Split paragraph"
    case sideBySide="Study beside note",swap="Swap sides",find="Find in PDF",quote="Insert citation"
    case undo="Undo",redo="Redo",zoomIn="Zoom In",zoomOut="Zoom Out",fit="Fit Page"
    var id:String {rawValue}

    var binding:KeyboardShortcut {
        let option:EventModifiers=[.option,.command],shift:EventModifiers=[.shift,.command]
        switch self {
        case .guide:return KeyboardShortcut("/")
        case .newNote:return KeyboardShortcut("n")
        case .search:return KeyboardShortcut("f",modifiers:shift)
        case .capture:return KeyboardShortcut("c",modifiers:option)
        case .review:return KeyboardShortcut("r",modifiers:option)
        case .calendar:return KeyboardShortcut("k",modifiers:option)
        case .focus:return KeyboardShortcut("t",modifiers:option)
        case .start:return KeyboardShortcut("t",modifiers:shift)
        case .note:return KeyboardShortcut("1",modifiers:option)
        case .reference:return KeyboardShortcut("2",modifiers:option)
        case .inspector:return KeyboardShortcut("j",modifiers:option)
        case .details:return KeyboardShortcut("i",modifiers:shift)
        case .write:return KeyboardShortcut("e",modifiers:shift)
        case .save:return KeyboardShortcut("s")
        case .split:return KeyboardShortcut(.return)
        case .sideBySide:return KeyboardShortcut("i",modifiers:option)
        case .swap:return KeyboardShortcut("s",modifiers:option)
        case .find:return KeyboardShortcut("f")
        case .quote:return KeyboardShortcut("k",modifiers:shift)
        case .undo:return KeyboardShortcut("z")
        case .redo:return KeyboardShortcut("z",modifiers:shift)
        case .zoomIn:return KeyboardShortcut("=")
        case .zoomOut:return KeyboardShortcut("-")
        case .fit:return KeyboardShortcut("0")
        }
    }

    var symbols:String {
        let modifiers=binding.modifiers
        let key=binding.key == .return ? "↩":String(binding.key.character).uppercased()
        return (modifiers.contains(.option) ? "⌥":"")+(modifiers.contains(.shift) ? "⇧":"")+"⌘"+key
    }

    func spoken(using translate:(String)->String)->String {
        var names=[String]()
        if binding.modifiers.contains(.option) {names.append(translate("Option"))}
        if binding.modifiers.contains(.shift) {names.append(translate("Shift"))}
        names.append(translate("Command"))
        let key=String(binding.key.character).uppercased()
        let special=["/":"Slash","=":"Equals","-":"Minus","\r":"Return"]
        names.append(special[key].map(translate) ?? key)
        return names.joined(separator:" + ")
    }
}

struct KeyboardGuide:View {
    let desk:Desk
    @Environment(\.dynamicTypeSize) private var size
    var body:some View {
        Section("Workspace") {rows([.newNote,.search,.capture,.review,.guide])}
        Section {
            rows([.calendar,.focus,.start])
        } header:{Text("Calendar and focus")} footer:{
            Text("Open Focus, check the task and duration, then use the start shortcut. An active timer stays in its original window.")
        }
        Section("Notes") {rows([.note,.write,.save,.split,.details])}
        Section {
            rows([.reference,.find,.quote])
            if UIDevice.current.userInterfaceIdiom == .pad {rows([.sideBySide,.swap,.inspector])}
        } header:{Text("Reference")} footer:{
            Text("Select a passage first. The shortcut inserts the quote. Use Link PDF page to attach a project PDF after review.")
        }
        Section("Writing") {rows([.undo,.redo,.zoomIn,.zoomOut,.fit])}
    }
    private func rows(_ keys:[WorkspaceKey])->some View {
        ForEach(keys){key in
            let layout=size.isAccessibilitySize ? AnyLayout(VStackLayout(alignment:.leading)):AnyLayout(HStackLayout())
            layout {
                Text(LocalizedStringKey(key.rawValue))
                if !size.isAccessibilitySize {Spacer(minLength:12)}
                Text(verbatim:key.symbols).font(.system(.body,design:.monospaced).weight(.medium))
                    .environment(\.layoutDirection,.leftToRight).foregroundStyle(Color.pine)
                    .accessibilityLabel(Text(verbatim:key.spoken(using:desk.book.region.label)))
            }.accessibilityElement(children:.combine).accessibilityIdentifier("shortcut."+key.rawValue)
        }
    }
}
