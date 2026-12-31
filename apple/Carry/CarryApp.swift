import SwiftUI

extension Color {
    static let pine = Color(UIColor { traits in
        traits.userInterfaceStyle == .dark ? UIColor(red:0.63,green:0.84,blue:0.71,alpha:1) : UIColor(red:0.13,green:0.345,blue:0.26,alpha:1)
    })
    static let paper = Color(UIColor { traits in
        traits.userInterfaceStyle == .dark ? UIColor(red:0.102,green:0.125,blue:0.11,alpha:1) : UIColor(red:1,green:0.996,blue:0.98,alpha:1)
    })
    static let shelf = Color(UIColor { traits in
        traits.userInterfaceStyle == .dark ? UIColor(red:0.082,green:0.102,blue:0.09,alpha:1) : UIColor(red:0.961,green:0.957,blue:0.93,alpha:1)
    })
}

@main
struct CarryApp: App {
    @UIApplicationDelegateAdaptor(CarryNoticeDelegate.self) private var noticeDelegate
    var body: some Scene {
        WindowGroup(for:WindowSlot.self) { $slot in
            WindowHost(slot:$slot)
        }
            .commands {
                PaperCommands()
                WorkspaceCommands()
            }
    }
}

struct CarryRoot: View {
    private var photoKeys:[String] {
        guard !desk.showLibrary,!desk.locked else {return []}
        let current=[desk.book.owner,desk.book.selected ?? "",desk.offline ? "offline":"online"]
        let images:[String]=desk.book.sections.compactMap{$0.photoLink?.id}
        return current+images
    }
    @Bindable var desk:Desk
    @State private var tools = InkTools()
    @Environment(\.scenePhase) private var phase
    @Environment(\.horizontalSizeClass) private var width

    @ViewBuilder private var currentView:some View {
        Group {
            if desk.locked { PrivateStart(desk:desk) }
            else if !desk.showLibrary,desk.editingDocument,desk.book.canEdit,let note=desk.book.selected {
                DocumentView(desk:desk,note:note).id(note)
            }
            else if !desk.showLibrary,desk.writing, desk.book.canEdit, let note = desk.book.selected {
                Handwriting(desk:desk,note:note,tools:tools).id(note)
            }
            else if width == .regular && UIDevice.current.userInterfaceIdiom == .pad { PadDesk(desk:desk) }
            else { PhoneDesk(desk:desk) }
        }
        .tint(.pine)
    }
    private var keys:Desk? {desk.locked || desk.panel != nil || desk.signingInHere || desk.busy || phase != .active ? nil:desk}
    private var tracked:some View {
        currentView.focusedSceneValue(\.currentDesk,keys)
        .onChange(of:width,initial:true){desk.wideDesk=width == .regular && UIDevice.current.userInterfaceIdiom == .pad}
        .task(id:RouteAttempt(route:desk.pendingRoute,office:desk.pendingOffice,owner:desk.session?.owner,active:phase == .active,available:desk.panel == nil && !desk.busy)) {
            if phase == .active, desk.panel == nil { await desk.followRoute() }
        }
        .task(id:phase == .active ? desk.session?.fileKey:nil) {
            if phase == .active,!desk.locked,!desk.book.offlinePacks.isEmpty {await desk.checkPacks()}
        }
        .task(id:photoKeys) {
            if !desk.showLibrary,!desk.locked,let space=desk.space,!desk.offline {
                await desk.preparePhotos(in:space.id,sections:desk.book.sections)
            }
        }
        .onChange(of:desk.book.owner) { tools = InkTools() }
        .onChange(of:desk.panel) {if desk.panel != .feedback {desk.focusedDiscussion=nil}}
        .onChange(of:desk.showLibrary ? nil:desk.book.selected,initial:true) {
            // A later change to the paragraph must never navigate away from the sheet.
            if !desk.showLibrary,let note = desk.book.selected,desk.book.writing?[note]==nil,!desk.locked {
                desk.setWriting(desk.writing)
            }
        }
    }
    var body:some View {
        tracked.background(SignInWindow(login:desk.signInSession))
        .modifier(AlertRefresh(desk:desk))
        .disabled(desk.signingInHere)
        .overlay { if phase != .active { PrivacyCover() } }
        .sheet(item:$desk.panel,onDismiss:{desk.finishEditorFocus()}) { panel in
            PanelView(desk:desk,panel:panel)
                .tint(.pine)
                .overlay { if phase != .active { PrivacyCover() } }
        }
        .task(id:RefreshContext(phase:phase,owner:desk.session?.owner,device:desk.account?.device,
                               online:TransferPath.shared.online,wifi:TransferPath.shared.wifi,
                               restricted:desk.book.syncLog?.unmetered==true,panel:desk.panel != nil)) {
            guard phase == .active else { return }
            desk.checkSessionExpiry()
            await desk.reconcileRemovals()
            await desk.receivePendingShares()
            var due=true
            while !Task.isCancelled {
                if due {
                    if desk.panel != nil {await desk.pollPanel()}
                    else {await desk.refresh(quiet:true)}
                }
                await desk.processAlertCallbacks()
                if Task.isCancelled {return}
                due=await desk.waitForChanges()
            }
        }
    }
}

private struct RefreshContext: Equatable {
    let phase: ScenePhase
    let owner,device:String?
    let online,wifi,restricted,panel:Bool
}

struct PrivacyCover: View {
    var body: some View {
        ZStack {
            Color.paper.ignoresSafeArea()
            Image(systemName:"square.3.layers.3d").font(.largeTitle).foregroundStyle(Color.pine)
        }
        .accessibilityHidden(true)
    }
}

struct PrivateStart: View {
    @Bindable var desk: Desk
    @State private var showDeletion=false
    @State private var showHelp=false
    @Environment(\.scenePhase) private var phase
    var body: some View {
        GeometryReader { layout in
            ScrollView {
                actions.frame(maxWidth:.infinity,minHeight:layout.size.height)
            }.scrollBounceBehavior(.basedOnSize)
        }.background(Color.paper)
    }

    private var actions:some View {
        VStack(spacing:20) {
            Image(systemName:"square.3.layers.3d").font(.largeTitle).foregroundStyle(Color.pine)
            Text("Carry").font(.system(.largeTitle,design:.serif,weight:.semibold))
            Notice(desk:desk)
            if !desk.removalTickets.isEmpty {
                Button("Deletion status"){showDeletion=true}
                    .accessibilityIdentifier("removal.status")
                    .sheet(isPresented:$showDeletion){RemovalProgress(desk:desk)}
            }
            if desk.hasUnsavedAccountChanges {
                Text("Some edits are only in memory. Free up space and sign back in to the original account before closing Carry.")
                    .font(.callout).foregroundStyle(.red)
            }
            if desk.blocked {
                Button("Try again") { desk.restore() }
            } else {
                Button {desk.signIn()} label:{
                    Text("Sign in").frame(minHeight:36)
                }.buttonStyle(.borderedProminent)
                Button {desk.openLocal()} label:{
                    Text("Open on-device drafts").frame(minHeight:44)
                }
            }
            Button("Help & service status"){showHelp=true}
                .accessibilityIdentifier("help.open")
                .sheet(isPresented:$showHelp){
                    NavigationStack {
                        HelpPanel(desk:desk,scope:.locked)
                            .toolbar {ToolbarItem(placement:.confirmationAction){Button("Done"){showHelp=false}}}
                    }.tint(.pine)
                    .overlay {if phase != .active {Color.paper.ignoresSafeArea()}}
                }
        }.multilineTextAlignment(.center).padding(24)
    }
}

struct PhoneDesk: View {
    @Bindable var desk: Desk
    var body: some View {
        DeskNavigation(desk:desk,tablet:false)
            .modifier(ReachableNavigation(desk:desk))
    }
}

struct PadDesk: View {
    @Bindable var desk: Desk
    var body: some View {
        NavigationSplitView {
            LibraryView(desk:desk,sidebar:true).navigationSplitViewColumnWidth(min:250,ideal:292,max:390)
        } detail: {
            DeskNavigation(desk:desk,tablet:true)
        }
        .navigationSplitViewStyle(.balanced)
    }
}

// Both layouts keep the list beneath the open note. iPad can keep its
// reference pane and sidebar without adding a third, always-visible list.
private struct DeskNavigation:View {
    @Bindable var desk:Desk
    let tablet:Bool
    var body:some View {
        NavigationStack {
            Group {
                if desk.landing == .today {TodayView(desk:desk)}
                else if !tablet && desk.landing == .spaces {LibraryView(desk:desk,sidebar:false)}
                else {NotesBrowserView(desk:desk)}
            }
            .navigationDestination(isPresented:Binding(get:{!desk.showLibrary},set:{desk.showLibrary = !$0})) {
                if tablet {StudyLayout(desk:desk)}
                else {EditorView(desk:desk)}
            }
        }
    }
}

struct Notice: View {
    @Bindable var desk: Desk
    var body: some View {
        if !desk.stored {
            Label("Changes are still in memory. Free up space or export your note before closing.",systemImage:"exclamationmark.triangle")
                .font(.callout).foregroundStyle(.red)
            Button("Retry local save") { desk.store() }
        }
        if !desk.message.isEmpty {
            HStack {
                Text(desk.message).font(.callout).frame(maxWidth:.infinity,alignment:.leading)
                Button("Dismiss",systemImage:"xmark") { desk.message = "" }.labelStyle(.iconOnly)
            }.padding(12).background(Color.pine.opacity(0.09),in:RoundedRectangle(cornerRadius:12))
        }
    }
}
