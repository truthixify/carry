import SwiftUI

// The primary window keeps the original store path. Scene restoration records
// only an opaque slot, never the current note, account, or a sign-in credential.
struct WindowSlot:Codable,Hashable,Identifiable {
    let id:UUID?
    var label:String { id.map{"Window "+String($0.uuidString.prefix(5))} ?? "Main window" }
}

struct WindowHost:View {
    @Binding var slot:WindowSlot?
    @State private var desk:Desk?
    @State private var link:URL?
    var body:some View {
        Group {
            if let desk {
                let region=desk.book.region
                CarryRoot(desk:desk)
                    .environment(\.locale,region.locale)
                    .environment(\.layoutDirection,region.direction)
            }
            else { PrivacyCover().onAppear(perform:connect) }
        }
        .onOpenURL {url in
            if let desk {desk.receive(url)}
            else {link=url}
        }
    }
    private func connect() {
        guard desk==nil else {return}
        var key=slot ?? WindowSlot(id:nil)
        if Desk.open(key) != nil {key=WindowSlot(id:UUID())}
        if key != slot {slot=key}
        let current=Desk(files:DeviceStore(window:key.id))
        desk=current
        if let url=link {current.receive(url);link=nil}
    }
}

extension Notebook {
    func separateWindow() -> Notebook {
        var next=Notebook()
        next.preferences=preferences
        if let account {
            next.account=account
            next.refreshed=refreshed
            if let current {
                next.selected=current.id
                next.writing=writing?[current.id].map{[current.id:$0]}
                if openDocument==current.id {next.openDocument=current.id}
                if let page=activePage,current.pages?.contains(where:{$0.id==page.id && !$0.removed})==true {
                    next.focusPage(page)
                    if let position=paperPosition {next.rememberPaper(position,note:current.id,page:page.id)}
                }
            } else {
                next.add(space:account.spaces.first(where:{$0.id==local?.write.space}))
            }
        } else if local != nil {
            next.copyLocalNote(from:self)
        } else {next.add()}
        return next
    }
}

struct WindowMenu:View {
    let desk:Desk
    @Environment(\.openWindow) private var open
    @Environment(\.supportsMultipleWindows) private var supported
    @Environment(\.dismissWindow) private var dismiss
    @State private var other:[WindowSlot]=[]
    var body:some View {
        if UIDevice.current.userInterfaceIdiom == .pad {
            Menu {
                Section(WindowSlot(id:desk.files.window).label) {
                    if desk.session != nil,desk.book.current != nil,!desk.writing,!desk.editingDocument {
                        Button("Compare drafts",systemImage:"rectangle.split.2x1"){
                            desk.panel = .windowDrafts
                        }.disabled(!desk.stored || desk.busy)
                    }
                    if supported {
                        Button(name,systemImage:"plus.rectangle.on.rectangle") {
                            guard !desk.locked,desk.stored else {return}
                            let key=WindowSlot(id:UUID())
                            do {
                                try desk.files.atWindow(key.id).write(desk.book.separateWindow(),session:desk.session)
                                open(value:key)
                                reload()
                            } catch {desk.message="Couldn't save a separate window. Free some storage and try again."}
                        }.keyboardShortcut("n",modifiers:[.command,.option]).disabled(!desk.stored)
                        if let competitor=desk.competitor {
                            Button("View competing draft",systemImage:"arrow.triangle.branch") {open(value:competitor)}
                        }
                        if desk.files.window != nil {
                            Button("Close this window",systemImage:"xmark.rectangle") {
                                dismiss(value:WindowSlot(id:desk.files.window))
                            }.disabled(!desk.stored)
                        }
                        ForEach(other) {key in
                            Button(key.label,systemImage:"macwindow") {open(value:key)}
                        }
                    } else {Text("Enable windowed apps on iPad to open another window.")}
                }
            } label:{Label("Note windows",systemImage:"rectangle.on.rectangle")}
                .onAppear(perform:reload)
                .onChange(of:desk.book.owner){reload()}
                .onChange(of:desk.competitor){reload()}
        }
    }
    private var name:String {
        if desk.session==nil {return "Copy local note to new window"}
        return desk.book.current==nil ? "New note window":"Open saved version in new window"
    }
    private func reload() {
        other=(try? desk.files.otherWindows(desk.session)) ?? []
    }
}
