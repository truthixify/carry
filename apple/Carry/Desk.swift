import SwiftUI

enum Panel: Identifiable {
    case shortcuts, inspector, windowDrafts, study, calendar, focus, spare, alerts, lastBar, sync, voice, memory, lecture, practice, office, ask, paper, tools
    case portable, sessions, clips, search, places, savePlace, intake, deviceSettings, localReview
    case account, review, history, space, projects, filing, archive, decisions, sources, sharing, feedback
    var id: Self { self }
}

@Observable @MainActor
final class Desk {
    let files:DeviceStore
    private let vault:any SessionVault
    private static let openDesks=NSHashTable<Desk>.weakObjects()
    private static weak var signingIn:Desk?
    static func open(_ key:WindowSlot)->Desk? {
        openDesks.allObjects.first{$0.files.window==key.id}
    }
    private var others:[Desk] {
        Self.openDesks.allObjects.filter{$0 !== self && $0.files.directory==files.directory}
    }
    func siblingBook(_ slot:WindowSlot,session credential:Session)throws->Notebook? {
        guard !locked,credential==session,slot.id != files.window else {return nil}
        if let live=others.first(where:{$0.files.window==slot.id}) {
            guard live.session==credential,!live.locked,live.stored else {return nil}
            return live.book
        }
        return try files.atWindow(slot.id).read(credential)
    }
    var competitor:WindowSlot? {
        guard let note=book.selected,let session,!locked else {return nil}
        return others.first { other in
            other.session==session && !other.locked && other.book.draft(note) != nil
        }.map{WindowSlot(id:$0.files.window)}
    }
    // A shared device lock takes effect synchronously, including in background scenes.
    private func updateOtherWindows() {
        for other in others {
            other.resetForWindowAccessChange()
            other.restore()
        }
    }
    private func resetForWindowAccessChange() {
        cancelEntrance()
        paperVisit=nil
        citedParagraph=nil
        pendingEditorFocus=nil
        receivedShare=nil
        if !stored,let session,!store() {interrupted[session.fileKey]=book}
        rendering.values.forEach{$0.cancel()}
        rendering.removeAll()
        photos.removeAll()
        book=Notebook()
        conversation=nil
        toolNote=nil;toolRequest=nil;toolSelection=nil;toolBlock=nil;toolSpace=nil;paperSpace=nil
        pendingOffice=nil;officeTarget = .index;officeSpace=nil
        lectureSelection=nil;lectureNote=nil;practiceSelection=nil;practiceSpace=nil
        memorySpace=nil;voiceSelection=nil;voiceSpace=nil;voiceNote=nil
        verifiedPacks=[];packSelection=nil;pauseRequested=true
        focusSelection=nil;timerWindow=nil
        session=nil
        signedOut=true
        history=[]
        reviewsID=nil
        panel=nil
        focusedDiscussion=nil
        chosenPassage=nil
        jumpID=nil
        stored=true
        offline=false
        resetLibrary()
    }
    let signInSession=SignInSession()
    private(set) var signingInHere=false
    private(set) var entrance:AccountEntrance?
    private var interrupted: [String:Notebook] = [:]
    private(set) var removalTickets:[RemovalTicket]=[]
    @ObservationIgnored var checkingRemoval=false
    var hasUnsavedAccountChanges: Bool { !interrupted.isEmpty }
    private(set) var session: Session?
    private(set) var book = Notebook()
    private(set) var busy = false
    private var sending: String?
    var decisionID:String?
    var decisionFilter="Review"
    var decisions:[Decision] {account?.library?.decisions?.filter{$0.owner==account?.owner} ?? []}
    var withdrawals:[Withdrawal] {book.withdrawals?.filter{$0.belongs(to:account)} ?? []}
    func inbox(_ id:String?=nil,tab:String="Review") {
        decisionID=id;decisionFilter=tab;panel = .decisions
    }
    private(set) var stored = true
    private(set) var blocked = false
    private(set) var offline = false
    var uploadProgress:[String:Int]=[:]
    @ObservationIgnored private var supportsWait=true
    @ObservationIgnored private var calendarRefresh:Task<Void,Never>?
    var panel: Panel? {didSet {if panel != .sync {syncNotice=nil}}}
    var syncNotice:AlertRef?
    var conversation:Conversation?
    var toolSpace:String?
    var toolNote:String?
    var toolSelection:String?
    var toolRequest:String?
    var toolBlock:String?
    var paperSpace:String?
    var officeTarget=OfficeLocation.index
    var pendingOffice:String?
    var officeSpace:String?
    var practiceSelection:String?
    var practiceSpace:String?
    var lectureSelection:String?
    var lectureNote:String?
    var memorySpace:String?
    var voiceSelection:String?
    var voiceNote:String?
    var voiceSpace:String?
    var focusSelection:AgendaOccurrence?
    private(set) var timerWindow:WindowSlot?
    var alertSelection:String?
    var selectedAlertGroup:Set<AlertRef>=[]
    @ObservationIgnored var noticeRetry=Date.distantPast
    var alertAgendaID:String?
    @ObservationIgnored private var deliveryRunning=false
    @ObservationIgnored private var deliveryRequested=false
    @ObservationIgnored var processingNotices=false
    @ObservationIgnored var repeatPush=false
    var transferring:String?
    var reportingPacks:Set<String>=[]
    var verifiedPacks:Set<String>=[]
    var checkingPacks:Set<String>=[]
    var packSelection:String?
    var pauseRequested=false
    var registeringPush=false
    var pushNotice:String?
    var receivedShare:DeviceInbox.Item?
    var sessionJob:String?
    var sessionBrief:String?
    var chosenPassage:(space:String,source:SourceSpot)?
    var jumpID:String?
    var paperVisit:HandwritingVisit?
    var citedParagraph:String? {didSet {reviewedCitation=nil}}
    private(set) var reviewedCitation:StudyCitation?
    var visibleClips:[CaptureMeta] {account?.library?.captures?.filter{$0.note==nil} ?? []}
    var places:[SavedPlace] {account?.library?.checkpoints ?? []}
    var editingDocument:Bool {
        get {book.openDocument != nil && book.openDocument==book.selected}
        set {book.openDocument=newValue ? book.selected:nil}
    }
    func setDocument(_ visible:Bool) {
        guard !locked else {return}
        editingDocument=visible
        if visible {book.setWriting(false)}
        store()
    }
    var message = ""
    var reviewsID: String?
    var history: [Note] = []
    @ObservationIgnored private var rendering: [String:Task<Void,Never>] = [:]
    var showLibrary = true
    @ObservationIgnored weak var draftEditor:UITextView?
    @ObservationIgnored var pendingEditorFocus:EditorFocusRequest?
    var referenceSearch=false
    var landing = Landing.notes
    var notesBrowser = NotesBrowser()
    var pendingRoute:CarryRoute?
    var focusedDiscussion:String?
    var openingRoute=false
    private(set) var signedOut = false
    var label: String { UIDevice.current.userInterfaceIdiom == .pad ? "iPad" : "iPhone" }
    var account: Account? { book.account }
    var selectedReview: Review? { account?.reviews.first { $0.write.note == book.selected } }
    var review: Review? {
        guard let reviewsID else { return selectedReview }
        return account?.reviews.first { $0.id == reviewsID }
    }
    var space: Space? {
        let id = book.local?.write.space ?? book.current?.space
        return account?.spaces.first { $0.id == id }
    }
    var isSaving: Bool { sending != nil && book.local?.pending?.operation == sending }
    var saveAction: String {
        if isSaving { return "Saving…" }
        if book.savePaused { return "Resume save" }
        return book.local?.pending == nil ? "Save to workspace" : "Retry save"
    }
    var status: String {
        if stored && book.savePaused { return "Save paused" }
        if stored && book.local?.pending?.needsPreview == true { return "Preparing pages" }
        if isSaving && stored { return saveAction }
        if offline && stored && session != nil {
            return book.local?.pending != nil ? "Offline · Waiting for a receipt" : "Offline · On this device"
        }
        if !stored { return "Unsaved on this device" }
        if book.local?.pending != nil { return "Waiting for a receipt" }
        if let draft = book.local {
            return isEmpty ? "On this device" :
                book.region.label("On this device")+" · "+book.region.time(draft.changed)
        }
        if let n = book.current { return "Revision \(n.revision) · \(n.updatedBy)" }
        return session == nil ? "On this device" : "Workspace"
    }
    var serverReady: Bool { session != nil && account != nil }
    var isEmpty: Bool { book.title.isEmpty && book.text.isEmpty && book.pages.isEmpty && book.sections.count<=1 }
    var writing: Bool {
        guard let note = book.selected else { return false }
        return book.writing?[note] ?? (book.text.isEmpty && (label == "iPad" || !book.visiblePages.isEmpty))
    }
    func setWriting(_ value:Bool) {
        book.setWriting(value)
        store()
    }

    func rememberPaper(_ position:PaperPosition, note:String, page:String, owner:String) {
        guard !locked, stored, book.owner == owner,
              book.rememberPaper(position,note:note,page:page) else { return }
        store()
    }

    func addSheets(_ restored:RestoredSheets,at target:RestoredSheets.Destination)throws {
        guard !locked,stored,!busy,session?.expired != true else {throw SheetFileError.changed}
        var edited=try restored.appending(to:book,at:target)
        edited.rememberLocation()
        do {try files.write(edited,session:session)}catch {throw SheetFileError.storage}
        book=edited
    }
    func arrange(_ change:PaperArrangement,from base:PaperArrangement)throws {
        guard !locked,stored else {throw CarryIssue.storage}
        var edited=book
        try edited.apply(change,from:base)
        edited.rememberLocation()
        try files.write(edited,session:session)
        book=edited
        restorePreviews()
    }
    func setPens(_ value:PenPreferences,note:String,owner:String) {
        guard !locked,stored,book.selected==note,book.owner==owner,book.preferences != value else { return }
        book.preferences=value
        store()
    }
    func setBookmarks(_ items:[PaperBookmark],note:String) {
        guard !locked,stored,book.selected==note else { return }
        let visible=Set(book.visiblePages.map(\.id))
        if book.bookmarks == nil { book.bookmarks=[:] }
        book.bookmarks?[note]=items.filter { visible.contains($0.page) && $0.position.valid }
        store()
    }
    func showPage(_ page:InkPage,position:PaperPosition?=nil) {
        guard !locked,stored,book.visiblePages.contains(where:{$0.id==page.id}) else { return }
        book.focusPage(page)
        if let position,let note=book.selected { book.rememberPaper(position,note:note,page:page.id) }
        book.setWriting(true)
        store()
    }

    // A page's original reaches the protected store before any rendering.
    // Stale renders can never replace the image of a later edit.
    func putPage(_ value:InkPage, in note:String, focus:Bool = true, position:PaperPosition? = nil) {
        guard !locked, book.selected == note else { return }
        var page = value
        page.stamp = newID()
        if let earlier = book.pages.first(where:{$0.id == page.id}),
           earlier.drawing != page.drawing || earlier.paper != page.paper { page.preview = Data() }
        book.put(page,focus:focus)
        if let position { book.rememberPaper(position,note:note,page:page.id) }
        guard store() else { return }
        preparePage(page,note:note)
    }

    private func restorePreviews() {
        guard !locked else { return }
        for draft in book.drafts {
            for page in draft.write.pages ?? [] where page.preview.isEmpty {
                preparePage(page, note:draft.id)
            }
        }
    }

    func preparePage(_ page:InkPage, note:String) {
        guard page.preview.isEmpty else { return }
        rendering[page.id]?.cancel()
        let owner = book.owner
        rendering[page.id] = Task { [weak self] in
            do {
                try await Task.sleep(for:.milliseconds(350))
                let image = try await InkRenderer.shared.preview(page)
                guard !Task.isCancelled, let self, !locked, book.owner == owner else { return }
                if book.receivePreview(note:note,page:page.id,stamp:page.stamp,data:image) { store() }
                rendering[page.id] = nil
            } catch {
                guard !Task.isCancelled, let self, book.owner == owner else { return }
                rendering[page.id] = nil
                message = CarryIssue.ink.localizedDescription
            }
        }
    }

    func reorderPage(_ page:InkPage, by offset:Int) {
        var ordered = book.visiblePages
        guard let index = ordered.firstIndex(where:{$0.id == page.id}), let id = book.selected,
              ordered.indices.contains(index+offset) else { return }
        ordered.swapAt(index,index+offset)
        for (index,var item) in ordered.enumerated() where item.rank != Double(index) {
            item.rank = Double(index)
            putPage(item,in:id,focus:false)
        }
    }
    var locked: Bool { signedOut || blocked }

    init(files:DeviceStore=DeviceStore(),vault:any SessionVault=Keychain()) {
        self.files=files
        self.vault=vault
        restore()
        if let session,!others.contains(where:{$0.files.window==files.window && $0.session==session}) {
            do {try DeviceInbox.clearRequests(for:session,files:files)}
            catch {message="Couldn’t clear a temporary request recording. Check storage."}
        }
        Self.openDesks.add(self)
    }

    func restore() {
        do {
            let requests=try files.removals().filter{$0.valid && $0.reference != nil && $0.expires>Date()}
            removalTickets=requests
            let entry=try files.openingEntry(vault:vault)
            pendingRoute = try? files.pendingRoute()
            let previous = entry == .account ? try vault.session() : nil
            signedOut = entry == .locked || (entry == .account && previous == nil)
            if let previous,requests.contains(where:{$0.fileKey==previous.fileKey && !$0.cleared}) {
                lock()
                message="A deletion was requested. Check deletion status before signing in again."
                return
            }
            if previous?.expired==true {
                if let previous {rememberRemovalCheck(previous)}
                lock()
                message="Your session expired. Sign in to reopen this workspace. Local drafts are saved."
                return
            }
            if let previous, previous.origin != Service.defaultOrigin {
                lock()
                message = "This build uses a different account service. Sign in again. Earlier drafts remain on this device."
                return
            }
            var value = signedOut ? Notebook() : try files.read(previous)
            if let previous,!signedOut {
                if let pending=interrupted[previous.fileKey] {
                    try files.write(pending,session:previous)
                    value=pending
                    interrupted[previous.fileKey]=nil
                }
                if value.account == nil,files.window != nil {
                    let main=try files.atWindow(nil).read(previous)
                    value.account=main.account
                    value.selected=main.account?.notes.first?.id
                }
            }
            resetLibrary()
            session = signedOut ? nil : previous
            book = value
            focusSelection=nil;timerWindow=nil
            book.reconcileAlertDevice()
            book.anchorFocus()
            blocked = false
            message = ""
            if !locked && session == nil && book.drafts.isEmpty { new() }
            // Only an explicitly opened secondary window should resume its
            // selected note. A regular launch always starts in the collection.
            if files.window != nil,book.selected != nil {showLibrary=false}
            restorePreviews()
        } catch {
            blocked = true
            message = CarryIssue.storage.localizedDescription
        }
    }

    @discardableResult
    func store() -> Bool {
        guard !locked else { return false }
        do {
            book.rememberLocation()
            try files.write(book,session:session)
            let recovered = !stored
            stored = true
            if recovered { restorePreviews() }
            return true
        } catch {
            stored = false
            return false
        }
    }

    var wideDesk=false
    func applyRevision(_ plan:StudyRevision,choices:[Int:Int])->Bool {
        guard !locked,stored,session?.expired==false,session?.owner==plan.point?.owner,
              let result=try? plan.applying(choices,to:book,paragraph:citedParagraph),
              changeBook({$0=result.book}) else {return false}
        if let match=result.match {reviewedCitation=match}
        else {citedParagraph=nil}
        return true
    }
    @discardableResult
    func insertPDFQuote(_ block:SectionBlock,link:StudyCitation)->Bool {
        guard !locked,stored,book.selected==link.note,link.source.permitted(in:book),book.canEdit,
              book.sections.count<500 else {message="Choose an editable note with room for another section.";return false}
        return changeBook {book in
            book.updateSections(book.sections+[block],command:"insert")
            guard book.sections.last?.key==block.key else {throw CarryIssue.unconfirmed}
            if book.study==nil {book.study=StudyBook()}
            book.study?.citations[block.key]=link
        }
    }
    func followQuote(_ paragraph:String,besideDraft:Bool=false) {
        guard !locked,stored,session?.expired != true,
              let citation=book.pdfCitation(for:paragraph) else {
            message="This source isn’t available in the current project.";return
        }
        var next=book.studyPane
        next.source=citation.source
        next.inspectorOpen=false
        next.visible=true
        next.move(citation.page)
        next.zoom=2
        next.x=citation.area.midX
        next.y=citation.area.midY
        guard changeBook({$0.changePane(next)}) else {return}
        citedParagraph=paragraph
        panel = besideDraft && wideDesk ? nil:.study
    }
    func setStudy(_ next:StudyPane) {
        guard !locked,book.studyScope != nil,next != book.studyPane else {return}
        if !next.visible || next.source != book.studyPane.source || next.page != book.studyPane.page {citedParagraph=nil}
        book.changePane(next)
        store()
    }
    func showSource(_ selected:StudySource?=nil) {
        var next=book.studyPane
        if let selected {
            guard selected.permitted(in:book) else {return}
            if next.source != selected {next.move(0)}
            next.source=selected
        }
        next.inspectorOpen=false
        next.visible=true
        setStudy(next)
        if !wideDesk || showLibrary || writing || editingDocument {panel = .study} else {panel=nil}
    }
    func hideSource() {
        var next=book.studyPane
        next.inspectorOpen=false
        next.visible=false
        setStudy(next)
        if panel == .study {panel=nil}
    }
    func saveStudy(_ mark:StudyMark,source:StudySource,index:Int) {
        guard !locked,book.studyPane.source==source,source.permitted(in:book) else {return}
        book.changeMark(mark,on:source,page:index)
        store()
    }
    func resumeProject(_ space:Space) {
        guard !locked,stored,let available=account?.spaces.first(where:{$0.id==space.id}) else {return}
        guard book.resume(space:available.id) else {new(in:available);return}
        showLibrary=false
        panel=nil
        store()
    }

    func receive(_ url:URL) {
        if url.isFileURL {openDocumentCopy(url);return}
        if let link=OfficeLink(url) {
            pendingOffice=link.code
            if session==nil,panel==nil,!blocked {panel = .account}
            else if panel == .office {showOffice(.visit(link.code));pendingOffice=nil}
            return
        }
        guard let route=CarryRoute(url,scheme:Service.callback) else {return}
        pendingRoute=route
        do {try files.pendingRoute(route)} catch {message="Keep Carry open to finish opening this link."}
        if session==nil && panel==nil && !blocked {panel = .account}
    }

    func clearRoute() {
        pendingRoute=nil
        do {try files.pendingRoute(nil)} catch {message="Couldn’t clear the saved link. Free space and try again."}
    }

    func followRoute() async {
        guard !openingRoute,!busy,!locked,stored,panel==nil,let session else {return}
        if let code=pendingOffice {
            pendingOffice=nil;showOffice(.visit(code));return
        }
        guard let route=pendingRoute else {return}
        let unavailable="This link isn’t available to this account. Choose another note in Spaces."
        guard session.owner==route.owner else {clearRoute();message=unavailable;return}
        openingRoute=true
        defer { openingRoute=false }
        do {
            let reply=try await submit(Call(action:"read"),session)
            guard self.session==session,!Task.isCancelled,pendingRoute==route,stored,!busy,!locked,panel==nil else {return}
            try update(reply,for:session)
            guard let snapshot=reply.data,stored,route.allows(snapshot) else {clearRoute();message=unavailable;return}
            if let thread=route.comment {
                let result=try await submit(SharedTarget(space:route.space,note:route.id).call(route.owner),session)
                guard self.session==session,!Task.isCancelled,pendingRoute==route,stored,!busy,!locked,panel==nil else {return}
                guard let room=result.room,room.space==route.space,let page=room.selected,page.id==route.id,
                      page.threads.contains(where:{$0.id==thread}) else {clearRoute();message=unavailable;return}
            }
            clearRoute()
            switch route.kind {
            case .note:select(route.id)
            case .comment:
                select(route.id)
                focusedDiscussion=route.comment
                panel = .feedback
            case .review:reviewsID=route.id;panel = .review
            case .decision:inbox(route.id)
            }
        } catch {
            guard !Task.isCancelled,pendingRoute==route,session==self.session else {return}
            if error is URLError {offline=true;message="Reconnect to check this link.";return}
            if case CarryIssue.offline=error {offline=true;message="Reconnect to check this link.";return}
            if case CarryIssue.service("signed_out",_)=error {explain(error);return}
            clearRoute()
            message=unavailable
        }
    }

    func select(_ id: String?,openPaper:Bool=false,resumeDocument:Bool=false) {
        guard stored else { return }
        book.rememberLocation()
        if !resumeDocument || openPaper || book.openDocument != id {editingDocument=false}
        book.selected = id
        if openPaper,book.canEdit,!book.visiblePages.isEmpty {book.setWriting(true)}
        if id != nil { showLibrary = false }
        store()
    }

    func new(in space: Space? = nil) {
        guard stored, !locked else { return }
        book.rememberLocation()
        editingDocument=false
        if book.local != nil && isEmpty && space == nil && book.local?.pending == nil {
            showLibrary = false
            if label == "iPad" { setWriting(true) }
            return
        }
        book.add(space:space)
        showLibrary = false
        store()
    }

    // UIKit can send the text and selection callbacks for one keystroke in
    // either order. Persist the new words and their insertion point together.
    func edit(title:String?=nil,text:String?=nil,selection:Selection?=nil) {
        guard !locked else {return}
        book.edit(title:title,text:text)
        if let selection,let text,let id=book.selected,book.text==text {
            let range=selection.range(in:text)
            book.selections[id]=Selection(start:range.location,length:range.length)
        }
        store()
    }
    func documentChange(_ sections:[SectionBlock],command:String,typing:String?=nil,cursor:SectionCursor?=nil) {
        guard !locked,book.canEdit else { return }
        guard sections.count<=500 else { message = "This note already has 500 sections.";return }
        book.updateSections(sections,command:command,typing:typing)
        if let cursor {recordSection(cursor)}
        store()
    }
    private func recordSection(_ cursor:SectionCursor) {
        guard let selected=book.selected else {return}
        if book.documentCursor==nil {book.documentCursor=[:]}
        book.documentCursor?[selected]=cursor
        if let i=book.drafts.firstIndex(where:{$0.id==selected}) {
            if book.drafts[i].sectionSelection==nil { book.drafts[i].sectionSelection=[:] }
            book.drafts[i].sectionSelection?[cursor.block]=cursor.selection
        }
    }
    func rememberSection(_ key:String,selection:Selection) {
        guard !locked,let selected=book.selected else {return}
        let cursor=SectionCursor(block:key,selection:selection)
        guard book.documentCursor?[selected] != cursor else {return}
        recordSection(cursor)
        store()
    }
    func recoverCopy() {
        guard !locked,stored,book.needsRecovery else { return }
        book.recoverCopy()
        editingDocument=false
        store()
    }
    func remember(_ selection: Selection, of id: String) {
        guard book.selected == id, book.selection != selection, !locked else { return }
        book.selections[id] = selection
        store()
    }
    func discard() {
        guard let draft = book.local, book.canDiscard, !busy, stored, !locked else { return }
        book.drafts.removeAll { $0.id == draft.id }
        book.selections.removeValue(forKey:draft.id)
        book.readingPositions?.removeValue(forKey:draft.id)
        book.pageSelection?.removeValue(forKey:draft.id)
        book.readingPages?.removeValue(forKey:draft.id)
        book.paperPositions?.removeValue(forKey:draft.id)
        book.bookmarks?.removeValue(forKey:draft.id)
        book.documentCursor?.removeValue(forKey:draft.id)
        editingDocument=false
        book.writing?.removeValue(forKey:draft.id)
        if book.current == nil { book.selected = book.drafts.first?.id ?? account?.notes.first?.id }
        if session == nil && book.selected == nil { new() }
        store()
    }

    func reloadRemovalTickets() {
        guard let saved=try? files.removals() else {return}
        let visible=saved.filter{$0.valid && $0.reference != nil && ($0.expires>Date() || $0.receipt != nil && !$0.cleared)}
        for desk in [self]+others {desk.removalTickets=visible}
    }
    private func rememberRemovalCheck(_ ended:Session) {
        guard ended.origin==Service.defaultOrigin else {return}
        do {try files.record(RemovalTicket(ended))}
        catch {return}
        Task {await self.reconcileRemovals()}
    }
    func lockUncertainRemoval(_ ticket:RemovalTicket) {
        if session?.fileKey==ticket.fileKey {
            lock()
            message=RemovalIssue.unconfirmed.localizedDescription
        }
        reloadRemovalTickets()
    }
    func clearRemovedAccount(_ ticket:RemovalTicket)throws {
        guard ticket.valid else {throw CarryIssue.wrongAccount}
        let key=ticket.fileKey
        let scenes=[self]+others
        if let desk=scenes.first(where:{$0.session?.fileKey==key}) {
            desk.lock()
            desk.message="This workspace was deleted. On-device drafts from before sign-in are still available."
        }
        for desk in scenes {
            desk.interrupted[key]=nil
            if let link=desk.pendingRoute,Session(owner:link.owner,origin:ticket.origin,token:"").fileKey==key {
                desk.pendingRoute=nil
            }
            if desk.entrance?.session.fileKey==key {desk.cancelEntrance()}
        }
        if let current=try vault.session(),current.fileKey==key {
            try files.remember(.locked)
            try vault.replace(with:nil)
        }
        try files.clearRemovedWorkspace(key,drop:files.directory==DeviceStore.home ? ShareDrop.configured:nil)
    }

    private func explain(_ error: Error) {
        if case let CarryIssue.service(code,_) = error, code == "signed_out" || code == "wrong_owner" {
            if code=="signed_out",let session {rememberRemovalCheck(session)}
            lock()
        }
        message = (error as? CarryIssue ?? .offline).localizedDescription
    }
    private func lock() {
        if book.alertJournal.settings.push || book.alertJournal.pushRemoval==true {PushTokens.end()}
        DeviceDelivery.shared.close()
        pushNotice=nil
        conversation=nil
        toolNote=nil;toolRequest=nil;toolSelection=nil;toolBlock=nil;toolSpace=nil;paperSpace=nil
        pendingOffice=nil;officeTarget = .index;officeSpace=nil
        lectureSelection=nil;lectureNote=nil;practiceSelection=nil;practiceSpace=nil
        voiceSelection=nil;voiceSpace=nil;voiceNote=nil
        verifiedPacks=[];packSelection=nil;pauseRequested=true
        selectedAlertGroup=[];alertSelection=nil;alertAgendaID=nil;syncNotice=nil
        cancelEntrance()
        paperVisit=nil
        citedParagraph=nil
        pendingEditorFocus=nil
        receivedShare=nil
        try? ShareDrop.configured?.close()
        // Access can end during an outstanding network call, after a local disk failure.
        // Lock the UI immediately. Only the same origin and owner may recover that copy.
        if !stored, let session, book.account?.owner == session.owner, !store() {
            interrupted[session.fileKey] = book
        }
        let didLock = (try? files.remember(.locked)) != nil
        for other in others { other.resetForWindowAccessChange() }
        rendering.values.forEach { $0.cancel() }
        rendering.removeAll()
        photos.removeAll()
        focusedDiscussion=nil
        resetLibrary()
        chosenPassage=nil
        jumpID=nil
        session = nil
        signedOut = true
        offline = false
        paperVisit=nil
        citedParagraph=nil
        pendingEditorFocus=nil
        book = Notebook()
        focusSelection=nil;timerWindow=nil
        history = []
        reviewsID = nil
        panel = nil
        editingDocument=false
        stored = true
        do { try vault.replace(with:nil) }
        catch {
            message = didLock ? "Your account is locked. Retry sign-in to replace its device key." :
                "Couldn’t finish signing out. Free device storage and retry before closing Carry."
        }
    }
    func openLocal() {
        guard !busy, session == nil else { return }
        do {
            let local = try files.read(nil)
            try vault.replace(with:nil)
            try files.remember(.local)
            updateOtherWindows()
            resetLibrary()
            book = local
            signedOut = false
            message = ""
            if book.drafts.isEmpty { new() }
            restorePreviews()
        } catch { explain(error) }
    }

    func signIn() {
        guard !busy,!blocked,stored,session==nil,entrance==nil else {return}
        guard Self.signingIn==nil,!others.contains(where:{!$0.stored}) else {
            message="Finish signing in or saving changes in the other window first."
            return
        }
        // Finish local input and persist the guest copy before opening the
        // system sheet. Never start sign-in from a view refresh or relaunch.
        signInSession.window?.endEditing(true)
        guard signedOut || store() else {return}
        Self.signingIn=self
        signingInHere=true
        busy=true
        message=""
        let draft = !locked && !isEmpty ? book.local?.write : nil
        Task {await completeSignIn(source:draft)}
    }

    private func completeSignIn(source:Write?) async {
        defer {
            busy=false
            signingInHere=false
            if entrance==nil,Self.signingIn === self {Self.signingIn=nil}
        }
        do {
            let base=try Service.origin(Service.defaultOrigin)
            let previous=try files.lastSignIn()
            let reply=try await signInSession.begin(origin:base,label:label)
            let pending=try AccountEntrance(reply,origin:base,label:label,source:source,previous:previous)
            guard session==nil,Self.signingIn === self,stored,!blocked,
                  !others.contains(where:{!$0.stored}) else {
                endUnclaimedSession(pending)
                message="Save your changes, then tap Sign in again."
                return
            }
            if pending.needsChoice {
                entrance=pending
                panel = .account
            } else {
                do {try openAccount(pending,current:pending.account,copy:false)}
                catch {endUnclaimedSession(pending);throw error}
            }
        } catch let error as CarryIssue {explainLogin(error)}
        catch is URLError {explainLogin(.offline)}
        catch {explainLogin(.storage)}
    }

    private func explainLogin(_ error:CarryIssue) {
        // A failed candidate session must never lock the notebook still in use.
        if panel == .account,entrance==nil,session==nil {panel=nil}
        if case .offline = error {
            message="Can’t reach Carry. Your local work is safe. Tap Sign in when connected."
        } else if case let .service(code,_) = error,["signed_out","wrong_owner","expired"].contains(code) {
            message=CarryIssue.expired.localizedDescription
        } else {message=error.localizedDescription}
    }

    private func endUnclaimedSession(_ pending:AccountEntrance) {
        let active=pending.session
        Task {
            _=try? await Service.shared.post(Call(action:"signOut",everywhere:false),at:active.origin,token:active.token)
        }
    }

    func cancelEntrance() {
        if Self.signingIn === self {
            signInSession.cancel()
            Self.signingIn=nil
        }
        guard let pending=entrance else {return}
        entrance=nil
        endUnclaimedSession(pending)
        message=""
    }

    func confirmEntrance(copy:Bool) async {
        guard !busy,stored,session==nil,let pending=entrance,Self.signingIn === self else {return}
        busy=true
        defer {busy=false}
        do {
            let reply=try await Service.shared.post(Call(action:"read"),at:pending.session.origin,token:pending.session.token)
            guard let current=reply.data,entrance?.session==pending.session,panel == .account else {throw CarryIssue.expired}
            try openAccount(pending,current:current,copy:copy)
        } catch {
            cancelEntrance()
            explainLogin(error as? CarryIssue ?? (error is URLError ? .offline:.storage))
        }
    }

    private func openAccount(_ pending:AccountEntrance,current:Account,copy:Bool) throws {
        guard session==nil,Self.signingIn === self,stored,!others.contains(where:{!$0.stored}) else {throw CarryIssue.storage}
        let active=pending.session
        let original=try interrupted[active.fileKey] ?? files.read(active)
        let value=try pending.opening(original,current:current,guest:locked ? nil:book,copy:copy)
        try files.write(value,session:active)
        try vault.replace(with:active)
        do {
            try files.rememberSignIn(PreviousSignIn(active))
            try files.remember(.account)
        } catch {
            try? vault.replace(with:nil)
            throw CarryIssue.storage
        }
        interrupted.removeValue(forKey:active.fileKey)
        receivedShare=nil
        try? ShareDrop.configured?.close()
        entrance=nil
        Self.signingIn=nil
        DeviceDelivery.shared.close(preserveRemoteOpen:true)
        pushNotice=nil
        voiceSelection=nil;voiceSpace=nil;voiceNote=nil
        verifiedPacks=[];packSelection=nil;pauseRequested=true
        selectedAlertGroup=[];alertSelection=nil;alertAgendaID=nil;syncNotice=nil
        resetLibrary()
        session=active
        signedOut=false
        book=value
        updateOtherWindows()
        restorePreviews()
        // A confirmed copy is an explicit request to continue that draft.
        showLibrary = !copy
        panel=nil
        if copy {message="Draft copied on this device. Save when you’re ready to sync."}
        else if pending.source != nil {message="Your original note stays on this device. Sign out and open local notes to return to it."}
        else {message=""}
    }
    // A fresh check must never replace the notebook session or copy a draft.
    // The caller is responsible for ending the short-lived session on every exit.
    func verifyAccount(_ expected:Session) async throws ->Session {
        guard session==expected,!locked,!busy,!blocked,stored,Self.signingIn==nil else {throw CarryIssue.unconfirmed}
        signInSession.window?.endEditing(true)
        Self.signingIn=self
        signingInHere=true
        busy=true
        defer {
            busy=false
            signingInHere=false
            if Self.signingIn === self {Self.signingIn=nil}
        }
        let response=try await signInSession.begin(origin:expected.origin,label:label)
        let candidate=try AccountEntrance(response,origin:expected.origin,label:label,source:nil,previous:PreviousSignIn(expected))
        guard session==expected,!locked,Self.signingIn === self,!Task.isCancelled,!candidate.different,
              candidate.account.device != account?.device else {
            if candidate.session != expected {endUnclaimedSession(candidate)}
            throw candidate.different ? CarryIssue.wrongAccount:CarryIssue.cancelled
        }
        return candidate.session
    }
    func accountRequest(_ change:AccountAction,as verified:Session?=nil) async throws ->Reply {
        guard let active=session,!locked,change.owner==nil || change.owner==active.owner else {throw CarryIssue.wrongAccount}
        let access=verified ?? active
        guard active.fileKey==access.fileKey else {throw CarryIssue.wrongAccount}
        try Task.checkCancellation()
        do {
            let result=try await submit(AccountRequest(change:change),access)
            guard session==active,!locked else {throw CarryIssue.cancelled}
            return result
        } catch {
            if session==active,access==active,case CarryIssue.service("signed_out",_)=error {explain(error)}
            throw error
        }
    }

    func saveRegion(_ values:AccountPreferences,owner:String?,version:Int) async throws {
        guard !busy,!locked,stored,session?.owner==owner,account?.owner==owner else {throw CarryIssue.wrongAccount}
        guard TimeZone(identifier:values.zone) != nil else {throw CarryIssue.unconfirmed}
        let previous=book.region
        if let owner {
            busy=true
            defer {busy=false}
            let change=AccountAction(kind:"save",owner:owner,version:version,profile:values)
            let reply=try await accountRequest(change)
            guard let info=reply.accountInfo,info.owner==owner,info.device==account?.device,
                  info.identity==account?.identity,info.profile==values,
                  info.version>=version,info.version>=(account?.library?.profile?.version ?? 0) else {
                throw CarryIssue.unconfirmed
            }
            if book.account?.library==nil {book.account?.library=ProjectLibrary(closed:[],activity:[])}
            book.account?.name=info.profile.displayName
            book.account?.library?.profile=SavedRegion(version:info.version,values:info.profile)
            book.account?.syncTag=nil
        } else {
            book.guestRegion=values
        }
        if previous.zone != values.zone {book.calendarStore?.zone=nil}
        guard store() else {throw CarryIssue.storage}
    }

    func deleteReviewedAccount(_ review:RemovalReview,includingOwnedProjects:Bool) async throws ->RemovalTicket {
        guard !busy,stored,session==review.original else {
            await cancelRemoval(review)
            throw RemovalIssue.review
        }
        busy=true
        defer {busy=false}
        do {
            let ticket=try await confirmRemoval(review,includingOwnedProjects:includingOwnedProjects)
            return ticket
        } catch {
            await cancelRemoval(review)
            throw error
        }
    }

    func signOut(everywhere: Bool = false) async {
        guard let session, !busy, stored else { return }
        busy = true
        defer { busy = false }
        message = ""
        do {
            let reply = try await submit(Call(action:"signOut",everywhere:everywhere),session)
            message = reply.message ?? ""
        } catch {
            message = "Signed out here. Revoke this device from another session to confirm server sign-out."
        }
        lock()
    }

    private func submit<T:Encodable>(_ input:T,_ session:Session) async throws -> Reply {
        try await Service.shared.post(input,at:session.origin,token:session.token)
    }

    private func exchange<T:Encodable>(_ input:T,session:Session,kind:String,measure:ServiceMeasure,
                                        limit:Int=SyncRequest.allowance) async throws->Reply {
        let original=account
        let sync=SyncRequest(original,limit:limit)
        var category=kind
        defer {
            if self.session==session,!locked,account?.owner==session.owner {
                book.ledger.count(category,measure.value)
            }
        }
        var reply=try await Service.shared.post(input,at:session.origin,token:session.token,measure:measure,
            unmetered:book.ledger.unmetered,sync:sync)
        guard self.session==session,!locked,original?.cursor==account?.cursor,original?.device==account?.device else {
            throw CarryIssue.unconfirmed
        }
        if let offer=reply.syncOffer {
            guard offer.matches(account) else {throw CarryIssue.unconfirmed}
            book.ledger.offer=offer
            store()
            throw CarryIssue.service("sync_limit","A larger download needs your approval. Open Sync to check the size.")
        }
        if let patch=reply.sync {
            guard let original,reply.data==nil,reply.unchanged != true else {throw CarryIssue.unconfirmed}
            reply.data=try patch.merge(original)
        }
        if kind=="Updates" {
            if reply.unchanged==true {category="Unchanged checks"}
            else if reply.sync==nil {category="Full refreshes"}
        }
        book.ledger.offer=nil
        return reply
    }

    private func updates(_ session:Session,limit:Int=SyncRequest.allowance) async throws->Reply {
        try await exchange(Call(action:"read",cursor:account?.cursor),session:session,kind:"Updates",
                           measure:ServiceMeasure(),limit:limit)
    }
    private func update(_ reply: Reply, for session:Session, matching op: String? = nil) throws {
        guard session == self.session, let info = reply.data, info.device == account?.device || account == nil,
              info.owner == session.owner else { throw CarryIssue.wrongAccount }
        if let op, reply.receipt?.operation != op { throw CarryIssue.unconfirmed }
        if book.account == nil { book.account = info }
        try book.accept(info,receipt:op == nil ? nil : reply.receipt,saveBase:reply.saveBase)
        if book.ledger.offer?.matches(info)==false {book.ledger.offer=nil}
        let accessible=Set(info.library?.files?.map(\.file) ?? [])
        photos=photos.filter {accessible.contains(String($0.key.prefix(while:{$0 != "@"})))} 
        offline = false
        store()
    }

    // Polling must leave Cancel and Close usable, even on a slow connection.
    // A foreground operation or a different session supersedes this read.
    func checkSessionExpiry() {
        if let session,session.expired {
            rememberRemovalCheck(session)
            lock()
            message="Your session expired. Sign in to reopen this workspace. Local drafts are saved."
        }
    }

    func waitForChanges() async ->Bool {
        func later(_ seconds:Double) async ->Bool {
            try? await Task.sleep(for:.seconds(seconds))
            return !Task.isCancelled
        }
        guard let session,let before=account,!locked,stored else {return await later(15)}
        guard !busy,!offline,transferring==nil,panel==nil else {return await later(3)}
        guard !book.ledger.unmetered || TransferPath.shared.wifi else {return await later(15)}
        guard book.ledger.offer?.matches(before) != true else {return await later(15)}
        if !supportsWait || book.activeChanges.contains(where:{!$0.held && $0.device==before.device}) {
            return await later(3)
        }
        let check=ForegroundCheck(device:before.device,cursor:before.cursor)
        let meter=ServiceMeasure()
        defer {
            if self.session==session,!locked {book.ledger.count("Foreground checks",meter.value)}
        }
        do {
            let reply=try await Service.shared.post(check,at:session.origin,token:session.token,
                measure:meter,unmetered:book.ledger.unmetered)
            guard self.session==session,!locked,!Task.isCancelled else {return false}
            guard let changed=reply.changed else {supportsWait=false;return await later(3)}
            if changed || before.cursor != account?.cursor || !book.activeChanges.isEmpty {return true}
            return Date().timeIntervalSince(book.ledger.lastCheck ?? .distantPast)>180
        } catch {
            guard !Task.isCancelled,self.session==session,!locked else {return false}
            if case let CarryIssue.service(code,_)=error {
                if code=="signed_out" || code=="wrong_owner" {explain(error);return false}
                if code=="invalid" {supportsWait=false}
            }
            return await later(3)
        }
    }

    func pollPanel() async {
        checkSessionExpiry()
        guard let session, let account, let displayed=panel else {return}
        if book.ledger.unmetered && !TransferPath.shared.wifi {return}
        if displayed == .calendar {
            // An open calendar refreshes in the background. Let an explicit
            // Undo wait for this read, then validate its exact series again.
            guard calendarRefresh==nil else {return}
            let check=Task { @MainActor in
                guard !Task.isCancelled,self.session==session,self.panel==displayed else {return}
                await self.refresh(quiet:true)
            }
            calendarRefresh=check
            defer {calendarRefresh=nil}
            await withTaskCancellationHandler {await check.value} onCancel:{check.cancel()}
            return
        }
        if displayed == .tools || displayed == .paper || displayed == .ask || displayed == .focus || displayed == .lecture || displayed == .practice || displayed == .memory || displayed == .voice || displayed == .spare || displayed == .alerts || displayed == .sync {
            await refresh(quiet:true)
            return
        }
        let job=account.worker.pendingCount?.operation
        guard [.sessions,.places,.search,.clips,.savePlace,.projects,.decisions].contains(displayed) || displayed == .account && job != nil else {return}
        if displayed == .clips && book.retryableClip != nil {await refresh(quiet:true);return}
        if displayed == .decisions && !withdrawals.isEmpty {
            await refresh(quiet:true)
            return
        }
        func current() -> Bool {
            !Task.isCancelled && !busy && !locked && stored && panel == displayed &&
            self.session == session && self.account?.cursor == account.cursor &&
            self.account?.worker.pendingCount?.operation == job
        }
        guard current() else { return }
        do {
            let reply = try await updates(session)
            guard current() else { return }
            if reply.unchanged != true { try update(reply,for:session) }
            offline = false
            if message == CarryIssue.offline.localizedDescription { message = "" }
        } catch {
            guard current() else { return }
            if error is URLError { offline = true }
            else if case CarryIssue.offline = error { offline = true }
            else { explain(error) }
        }
    }

    // A cold push can predate the cached notebook, even on a valid device.
    // Resolve its private destination only after a current server read.
    func authorizeNotice() async ->Bool {
        guard let session,!locked,stored,!busy else {return false}
        busy=true
        defer {busy=false}
        do {
            let result=try await submit(Call(action:"read"),session)
            guard self.session==session,!locked else {return false}
            try update(result,for:session)
            return stored
        } catch {
            guard self.session==session,!locked else {return false}
            if error is URLError {offline=true}
            if !Task.isCancelled {explain(error)}
            return false
        }
    }

    func approveDownload(_ offer:SyncOffer) async {
        guard offer.matches(account),offer.bytes<=100_000_000 else {return}
        await refresh(limit:offer.bytes)
    }
    func refresh(quiet:Bool = false,limit:Int=SyncRequest.allowance) async {
        checkSessionExpiry()
        if quiet,transferring != nil || book.ledger.offer?.matches(account)==true {return}
        if book.syncLog?.unmetered==true && !TransferPath.shared.wifi {
            if !quiet {message="Sync is waiting for unmetered Wi-Fi. You can change this on the Sync screen."}
            return
        }
        guard let session, !busy, !locked, stored else { return }
        busy = true
        defer { busy = false }
        do {
            let response = try await updates(session,limit:limit)
            guard self.session == session, !locked else { return }
            book.ledger.lastCheck=Date()
            if response.unchanged == true { book.refreshed = Date() }
            else { try update(response,for:session) }
            offline = false
            if !quiet || message == CarryIssue.offline.localizedDescription { message = "" }
            try await flushChanges(session,manual:!quiet)
        } catch {
            guard !Task.isCancelled,self.session==session else { return }
            // The background poll should not displace the paper while a stroke is in progress.
            if error is URLError { offline = true }
            else if case CarryIssue.offline = error { offline = true }
            else { explain(error); return }
            if quiet { return }
            explain(error)
        }
    }

    private func flushChanges(_ session:Session,manual:Bool) async throws {
        // A single inaccessible project must not prevent another project’s
        // work from reaching the service. Recheck the owner between replies.
        func authorized()->Bool { self.session==session && !locked && stored && !Task.isCancelled }
        func recover(_ error:Error)throws {
            guard authorized() else {throw error}
            if case let CarryIssue.service(code,_)=error,["wrong_owner","signed_out"].contains(code) {throw error}
            if error is CancellationError {throw error}
            if error is URLError {offline=true}
            if case CarryIssue.offline=error {offline=true}
        }
        if !book.activeChanges.isEmpty {
            book.rememberDependencies()
            guard store() else {throw CarryIssue.storage}
        }
        for item in withdrawals where book.canDeliver(item.operation,manual:manual) {
            guard authorized() else {return}
            do {try await deliverDecision(item.call,session)}
            catch {try recover(error)}
        }
        for item in book.clips.filter({clip in
            guard clip.device==account?.device,clip.problem==nil,let log=book.delivery(clip) else {return false}
            return log.automatic(manual ? .distantFuture:Date())
        }).prefix(4) {
            guard authorized() else {return}
            do {try await deliverClip(item,session)}
            catch {try recover(error)}
        }
        let saves=try book.queuedSaves(for:session.owner,now:manual ? .distantFuture:Date())
        for write in saves.prefix(12) {
            guard authorized() else {return}
            do {
                if try await needsDelivery(write,session) {try await deliver(write,session,showReview:false)}
            }
            catch {try recover(error)}
        }
        for send in [flushAgenda,flushFocus,flushShortWork,flushLessons,flushPaper,flushTools,flushAlerts] {
            guard authorized() else {return}
            do {try await send(session,manual)}
            catch {
                try recover(error)
                if case CarryIssue.service=error {explain(error)}
            }
        }
    }

    private func needsDelivery(_ write:Write,_ session:Session) async throws ->Bool {
        guard let account,self.session==session,!locked,write.owner==account.owner else {throw CarryIssue.wrongAccount}
        let entry=book.delivery(write)
        let missing=write.base>0 && book.note(write.note)?.space != write.space
        let uncertain=entry.attempts>0 && Date().timeIntervalSince(entry.firstAttempt ?? entry.changed)>=7*86400
        guard missing || uncertain else {return true}
        var accepted:Receipt?
        if entry.attempts>0 {
            do {
                let reply=try await submit(Call(action:"receipt",operation:write.operation),session)
                guard let record=reply.receipt,record.operation==write.operation,record.note==write.note,
                      record.review != nil || record.revision != nil else {throw CarryIssue.unconfirmed}
                accepted=record
            } catch CarryIssue.service("unconfirmed",_) { }
        }
        guard self.session==session,!locked,stored,let i=book.drafts.firstIndex(where:{$0.pending==write}) else {return false}
        if missing {
            if let accepted {try book.ledger.accept(entry,accepted)}
            else {book.ledger.entries.removeValue(forKey:write.operation)}
            book.drafts[i].pending=nil
            book.drafts[i].queuedBy=nil
            book.drafts[i].write.operation=newID()
            book.drafts[i].deliveryFailure="This note moved or is unavailable. Open the draft to recover a separate copy."
        } else if accepted != nil {
            // An identical operation fetches the receipt together with its exact
            // accepted base, including later edits that must remain unsent.
            return true
        } else {
            var pending=entry
            pending.held=true;pending.retry=nil;pending.retryAllowed=false
            pending.issue="The receipt is unavailable. Compare the saved note and history before retrying this same edit."
            book.ledger.entries[entry.id]=pending
        }
        guard store() else {throw CarryIssue.storage}
        return false
    }

    private func sendQueued<T:Encodable>(_ input:T,id:String,session:Session,
                                        apply:(inout Notebook,Reply)throws->Void) async throws {
        guard self.session==session,!locked,stored,let device=account?.device,
              var entry=book.ledger.entries[id] ?? book.activeChanges.first(where:{$0.id==id}),
              entry.device==device,entry.owner==session.owner,entry.confirmed==nil else {throw CarryIssue.wrongAccount}
        entry.begin(device)
        book.ledger.entries[id]=entry
        guard store() else {throw CarryIssue.storage}
        do {
            let reply=try await transferRequest(input,session:session,entry:&entry)
            guard self.session==session,!locked,stored,book.activeChanges.contains(where:{$0.id==id}) else {return}
            book.ledger.entries[id]=entry
            try book.acceptQueued(id,reply,apply:apply)
            offline=false
        } catch {
            guard self.session==session,!locked,book.activeChanges.contains(where:{$0.id==id}) else {return}
            entry.failed(error)
            book.ledger.entries[id]=entry
            store()
            throw error
        }
    }

    func save() async {
        guard !busy, stored, let session else { return }
        guard let candidate = book.local?.pending ?? book.local?.write else { return }
        guard candidate.title.utf16.count <= 200, candidate.text.utf16.count <= 100_000 else {
            message = "Keep the title under 201 characters and the note under 100,001. Your draft is on this device."
            return
        }
        guard let write = book.queue(prepareLater:true), store() else { return }
        busy = true
        defer { busy = false }
        message = ""
        do { try await deliver(write,session,showReview:true) }
        catch {
            if error is URLError { offline = true }
            else if case CarryIssue.offline = error { offline = true }
            explain(error)
        }
    }

    private func deliver(_ write:Write, _ session:Session, showReview:Bool) async throws {
        guard session == self.session, write.owner == session.owner,
              book.draft(write.note)?.queuedBy == account?.device,
              book.draft(write.note)?.pending == write else { throw CarryIssue.wrongAccount }
        guard let device=account?.device else {throw CarryIssue.wrongAccount}
        if book.ledger.unmetered && !TransferPath.shared.wifi {
            message="Your note is saved here. Sync will resume on Wi-Fi."
            return
        }
        var progress=book.delivery(write)
        progress.begin(device)
        book.ledger.entries[progress.id]=progress
        guard store() else {throw CarryIssue.storage}
        sending = write.operation
        defer { sending = nil }
        do {
            for page in write.pages ?? [] where page.preview.isEmpty {
                let bytes = try await InkRenderer.shared.preview(page)
                try Task.checkCancellation()
                guard self.session == session, stored else { return }
                try book.preparePending(write,page:page,image:bytes)
            }
            if write.needsPreview && !store() { return }
            guard stored, let prepared = book.draft(write.note)?.pending,
                  prepared.operation == write.operation, !prepared.needsPreview else { throw CarryIssue.unconfirmed }
            let measure=ServiceMeasure()
            let response:Reply
            do {
                response=try await exchange(prepared,session:session,kind:"Note changes",measure:measure)
            } catch {progress.account(measure.value);throw error}
            guard self.session==session,!locked else {return}
            progress.account(measure.value)
            book.ledger.entries[write.operation]=progress
            try update(response,for:session,matching:write.operation)
            if showReview, panel == nil, book.selected == write.note,
               let id = response.receipt?.review, account?.reviews.contains(where:{$0.id == id}) == true {
                reviewsID = id
                panel = .review
            }
        } catch {
            guard self.session==session,!locked else {return}
            progress.failed(error)
            book.ledger.entries[write.operation]=progress
            let refused: Bool
            switch error {
            case CarryIssue.ink: refused = write.needsPreview
            case let CarryIssue.service(code,_):
                refused = ["invalid","note_invalid","unavailable","changed","id_reused","size","retired","moved","closed","document_invalid","unsupported_block"].contains(code)
            default: refused = false
            }
            if refused, let i = book.drafts.firstIndex(where:{$0.pending?.operation == write.operation}) {
                book.drafts[i].pending = nil
                book.drafts[i].queuedBy = nil
                book.drafts[i].deliveryFailure=progress.issue
                book.ledger.entries.removeValue(forKey:write.operation)
                book.drafts[i].write.operation = newID()
            }
            store()
            throw error
        }
    }

    private func deliverDecision(_ call:DecisionCall,_ session:Session) async throws {
        do {
            if let item=withdrawals.first(where:{$0.operation==call.operation}) {
                try await sendQueued(call,id:call.operation,session:session){book,reply in
                    guard let data=reply.data,data.device==item.device,data.owner==item.owner,
                          reply.receipt?.decision==item.decision else {throw CarryIssue.unconfirmed}
                    try book.accept(data)
                    book.withdrawals?.removeAll{$0.operation==call.operation}
                }
                if self.session==session,!locked {store()}
                return
            }
            let reply=try await submit(call,session)
            guard session==self.session,!locked,reply.receipt?.operation==call.operation,
                  let result=reply.receipt?.decision else { throw CarryIssue.unconfirmed }
            try update(reply,for:session)
            if call.command.kind=="prepare" || call.command.kind=="amend" {decisionID=result}
        } catch {
            if case let CarryIssue.service(code,_) = error, ["closed_decision","version","unavailable","closed","retired"].contains(code),
               session==self.session,book.withdrawals?.contains(where:{$0.operation==call.operation})==true {
                book.withdrawals?.removeAll{$0.operation==call.operation}
                book.ledger.entries.removeValue(forKey:call.operation)
                store()
            }
            throw error
        }
    }

    @discardableResult
    func decide(_ space:String,_ command:SectionBlock,operation:String=newID()) async -> Bool {
        guard let session,let account,!locked,stored,!busy else {return false}
        busy=true;message=""
        defer {busy=false}
        var call=DecisionCall(owner:account.owner,operation:operation,space:space,command:command)
        if command["choice"]?.string=="withdraw" {
            guard let item=decisions.first(where:{$0.id==command["decision"]?.string && $0.version==command["version"]?.integer}),
                  item.space==space else {return false}
            let queued=Withdrawal(item,device:account.device)
            book.withdrawals=(book.withdrawals ?? [])+[queued]
            guard store() else {return false}
            call=queued.call
        }
        do {
            try await deliverDecision(call,session)
            return true
        } catch {
            explain(error)
            return false
        }
    }

    private(set) var photos:[String:Data]=[:]
    func preparePhotos(in space:String,sections:[SectionBlock]) async {
        guard let session else {return}
        for reference in sections.compactMap(\.photoLink) {
            guard account?.library?.files?.contains(where:{$0.space==space && $0.file==reference.file})==true else {continue}
            guard !Task.isCancelled,session==self.session,!locked else {return}
            if photos[reference.id] != nil {continue}
            if let item=await readFile(space,reference.file,reference.revision,include:"preview"),
               item.meta.digest==reference.digest,let preview=item.thumbnail,let bytes=Data(base64Encoded:preview),
               !Task.isCancelled,session==self.session {
                photos[reference.id]=bytes
            }
        }
    }
    func readFile(_ space:String,_ file:String,_ revision:String?,include:String="details") async -> FileViewData? {
        guard let session,!locked,account?.spaces.contains(where:{$0.id==space})==true else {return nil}
        do {
            let call=FileCall(action:"readSource",owner:session.owner,space:space,file:file,revision:revision,include:include)
            let result=try await submit(call,session)
            guard !Task.isCancelled,session==self.session,!locked,let value=result.sourceFile,
                  account?.library?.files?.contains(where:{$0.file==file && $0.space==space})==true,
                  value.meta.file==file,value.meta.space==space,revision==nil || value.meta.revision==revision else {return nil}
            return value
        } catch {
            if session==self.session && !Task.isCancelled {
                if case let CarryIssue.service(code,_) = error,code=="signed_out" || code=="wrong_owner" {explain(error)}
                else if include != "preview" {explain(error)}
            }
            return nil
        }
    }

    var proposals:[Contribution] {book.proposals?.filter{$0.belongs(account)} ?? []}
    @discardableResult func keepProposal(_ value:Contribution,remove:Bool=false)->Bool {
        guard !locked,value.belongs(account) else {return false}
        var local=book.proposals ?? []
        local.removeAll{$0.id==value.id}
        if !remove && !value.text.isEmpty {local.append(value)}
        book.proposals=local.isEmpty ? nil:local
        return store()
    }
    func sendProposal(_ item:Contribution) async ->Bool {
        guard item.belongs(account),let receipt=await projectCall(item.request)?.receipt else {return false}
        keepProposal(item,remove:true)
        message=receipt.review==nil ? "Paragraph saved.":"A competing edit is waiting for owner review."
        return true
    }
    @discardableResult func collaborate(_ command:SectionBlock) async ->Bool {
        let call=ShareCall(action:"collaborate",owner:account?.owner,operation:newID(),command:command)
        return await projectCall(call)?.receipt != nil
    }
    func readShared(_ call:ShareCall) async ->Reply? {await readBound(call)}
    func readBound<T:WorkspaceCall>(_ call:T) async ->Reply? {
        guard let session,!locked,call.owner==session.owner,call.operation==nil else {return nil}
        do {
            let reply=try await submit(call,session)
            guard !Task.isCancelled,self.session==session,!locked else {return nil}
            return reply
        } catch {
            if !Task.isCancelled,self.session==session {explain(error)}
            return nil
        }
    }

    func openDeviceMatch(_ hit:DeviceSearch.Hit,stamp:DeviceSearch.Stamp)throws {
        guard stored,!locked,session?.owner==account?.owner,session?.expired != true else {throw CarryIssue.wrongAccount}
        var next=book
        next.rememberLocation()
        try next.openDeviceMatch(hit,stamp:stamp)
        try files.write(next,session:session)
        book=next
        jumpID=hit.anchor==nil ? nil:newID()
        showLibrary=false
        panel=nil
    }

    func openSection(note:String,revision:Int?=nil,block:String?=nil,start:Int?=nil,end:Int?=nil,passage:SourceSpot?=nil) {
        guard stored,!locked,let original=book.note(note) else {return}
        do {
            try book.openSection(note:note,revision:revision,block:block,start:start,end:end)
            guard store() else {return}
            if let passage {chosenPassage=(original.space,passage)}
            jumpID=block==nil ? nil:newID()
            showLibrary=false;message="";panel=nil
        } catch {explain(error)}
    }
    @discardableResult func queueClip(_ item:QueuedClip)->Bool {
        guard !locked,stored,item.valid(for:account?.owner),account?.device==item.device,
              !book.clips.contains(where:{$0.id==item.id}) else {return false}
        book.localCaptures=book.clips+[item]
        if store() {return true}
        book.localCaptures?.removeAll{$0.id==item.id}
        message="Couldn’t store the capture. Keep it open and free space."
        return false
    }
    func forgetClip(_ item:QueuedClip) {
        guard stored,!locked,!busy,let session,let account,
              item.valid(for:session.owner),let operation=item.call.operation,
              !book.spare.pending.contains(where:{$0.clip==item.id}) else {return}
        guard changeBook({draft in
            draft.localCaptures?.removeAll{$0.id==item.id}
            draft.ledger.entries.removeValue(forKey:operation)
        }) else {return}
        if item.device==account.device,let original=item.call.command?.body?.original,original.bytes>PackBudget.chunk,
           var upload=try? UploadCall(item,account:account,original:original) {
            upload.command = .init(kind:"discard")
            Task {_ = try? await Service.shared.post(upload,at:session.origin,token:session.token)}
        }
    }
    private func deliverClip(_ item:QueuedClip,_ session:Session) async throws {
        guard let account,item.device==account.device,item.valid(for:session.owner),
              let current=book.clips.first(where:{$0.id==item.id}),current.call.operation==item.call.operation,
              var entry=book.delivery(item) else {throw CarryIssue.wrongAccount}
        guard !book.ledger.unmetered || TransferPath.shared.wifi else {return}
        entry.begin(account.device)
        book.ledger.entries[entry.id]=entry
        guard store() else {throw CarryIssue.storage}
        defer {uploadProgress[item.id]=nil}
        do {
            let reply:Reply
            if let original=item.call.command?.body?.original,original.bytes>PackBudget.chunk {
                reply=try await uploadOriginal(item,original:original,session:session,account:account,entry:&entry)
            } else {
                reply=try await transferRequest(item.call,session:session,entry:&entry)
            }
            guard self.session==session,!locked else {return}
            book.ledger.entries[entry.id]=entry
            try book.acceptClip(item,reply:reply)
            offline=false;store()
        } catch {
            guard self.session==session,!locked else {return}
            entry.failed(error)
            book.ledger.entries[entry.id]=entry
            if entry.held,let index=book.clips.firstIndex(where:{$0.id==item.id}) {
                book.localCaptures?[index].problem=entry.issue
            }
            store()
            throw error
        }
    }
    private func transferRequest<T:Encodable>(_ input:T,session:Session,entry:inout DeliveryEntry) async throws->Reply {
        guard self.session==session,!locked,stored,entry.device==account?.device else {throw CarryIssue.wrongAccount}
        try Task.checkCancellation()
        let meter=ServiceMeasure()
        defer {
            entry.account(meter.value)
            if self.session==session,!locked {book.ledger.count(entry.kind=="Capture" ? "Captures":"Other queued changes",meter.value)}
        }
        return try await Service.shared.post(input,at:session.origin,token:session.token,measure:meter,unmetered:book.ledger.unmetered)
    }
    private func uploadOriginal(_ item:QueuedClip,original:CaptureBody.Original,session:Session,
                                account:Account,entry:inout DeliveryEntry) async throws ->Reply {
        var call=try UploadCall(item,account:account,original:original)
        let header=call.command.metadata
        let result=try await transferRequest(call,session:session,entry:&entry)
        if result.receipt != nil {return result}
        var response=try call.validated(result,original:original)
        while true {
            guard self.session==session,!locked,stored,book.clips.contains(where:{$0.id==item.id && $0.call.operation==entry.id}) else {throw CarryIssue.wrongAccount}
            entry.offset=response.offset;entry.expires=response.expires
            book.ledger.entries[entry.id]=entry
            uploadProgress[item.id]=entry.offset
            if response.offset==original.bytes {break}
            let end=min(original.bytes,response.offset+PackBudget.chunk)
            let piece=original.data.subdata(in:response.offset..<end)
            call.command=UploadCall.Command(kind:"part",offset:response.offset,hash:piece.sha256,data:piece)
            let reply=try await transferRequest(call,session:session,entry:&entry)
            response=try call.validated(reply,original:original,after:end)
        }
        // Keep an uncertain final attempt linked to this exact operation.
        // On restart begin checks the durable server receipt before sending data.
        guard store() else {throw CarryIssue.storage}
        call.command=UploadCall.Command(kind:"finish",metadata:header)
        return try await transferRequest(call,session:session,entry:&entry)
    }
    func releaseUpload(_ item:UploadReservation,owner:String,device:String) async throws {
        guard !busy,!locked,stored,let session,let account,session.owner==owner,account.owner==owner,
              account.device==device,item.valid,!session.expired else {throw CarryIssue.wrongAccount}
        for window in try files.otherWindows(session) {
            guard let other=try siblingBook(window,session:session),other.account?.owner==owner,
                  !other.clips.contains(where:{$0.call.operation==item.transfer}) else {throw UploadReleaseIssue.otherWindow}
        }
        let index=book.clips.firstIndex{$0.call.operation==item.transfer || $0.id==item.clip}
        guard book.ledger.entries[item.id]?.confirmed==nil else {throw CarryIssue.unconfirmed}
        if let index {
            guard item.matches(book.clips[index],account:account) else {throw CarryIssue.unconfirmed}
            guard changeBook({try $0.holdUpload(item,at:index)}) else {throw CarryIssue.storage}
        }
        busy=true
        defer {busy=false}
        let call=ReleaseUpload(item,in:account)
        let reply=try await Service.shared.post(call,at:session.origin,token:session.token,unmetered:book.ledger.unmetered)
        guard self.session==session,self.account?.device==device,!locked else {throw CarryIssue.wrongAccount}
        try call.validate(reply)
        if index != nil {
            guard changeBook({$0.confirmRelease(item)}) else {throw CarryIssue.storage}
        }
    }
    func sendClip(_ item:QueuedClip) async {
        guard let session,let account,!locked,stored,!busy,item.valid(for:session.owner),
              let index=book.clips.firstIndex(where:{$0.id==item.id && $0.call.operation==item.call.operation}) else {return}
        var chosen=book.clips[index]
        guard book.captureDestinationAvailable(chosen) else {
            message=String(localized:"The original project or task is unavailable. Keep the local copy and check access.")
            return
        }
        guard !book.ledger.unmetered || TransferPath.shared.wifi else {
            message=String(localized:"Waiting for unmetered Wi-Fi.")
            return
        }
        chosen.device=account.device;chosen.problem=nil
        book.localCaptures?[index]=chosen
        guard store() else {return}
        busy=true;message=""
        defer {busy=false}
        do {try await deliverClip(chosen,session)}
        catch {
            guard self.session==session else {return}
            if error is URLError {offline=true}
            if case CarryIssue.offline=error {offline=true}
            explain(error)
        }
    }
    func projectCall<T:WorkspaceCall>(_ call:T) async -> Reply? {
        guard let session,!busy,!locked,stored,call.owner==session.owner else { return nil }
        busy=true
        defer { busy=false }
        message=""
        do {
            let reply=try await submit(call,session)
            guard session==self.session,!locked else { return nil }
            if let op=call.operation {
                guard reply.receipt?.operation==op else { throw CarryIssue.unconfirmed }
                try update(reply,for:session)
            } else if reply.data != nil {
                try update(reply,for:session)
            }
            return reply
        } catch {
            explain(error)
            return nil
        }
    }

    @discardableResult
    func organize(_ space:String,_ change:SectionBlock,cursor:String?=nil) async -> Reply? {
        await projectCall(Call(action:"organize",owner:account?.owner,operation:newID(),
                               cursor:cursor ?? account?.cursor,space:space,change:change))
    }
    func perform(_ call:Call) async {
        guard let session, !busy, stored else { return }
        busy = true
        defer { busy = false }
        message = ""
        do {
            let response:Reply
            if call.action=="history" {
                let meter=ServiceMeasure()
                defer {if self.session==session,!locked {book.ledger.count("History",meter.value)}}
                response=try await Service.shared.post(call,at:session.origin,token:session.token,measure:meter)
            } else {response=try await submit(call,session)}
            if let items=response.history {
                guard call.note==book.selected,session==self.session else {return}
                if let before=call.before {
                    guard history.last?.revision==before,panel == .history else {return}
                    history += items
                } else {history=items;panel = .history}
                return
            }
            guard response.receipt?.operation == call.operation else { throw CarryIssue.unconfirmed }
            try update(response,for:session)
            if call.action == "space", let space = account?.spaces.first(where:{$0.id == call.space}) { new(in:space) }
            if call.action == "resolve" { select(response.receipt?.note); reviewsID = nil }
            if !["revoke","countText","cancelCount"].contains(call.action) { panel = nil }
        } catch { explain(error) }
    }
}

extension Desk {
    @discardableResult
    func changeAgenda(_ edit:(inout Notebook)throws->Void)->Bool {
        guard !locked,stored else {return false}
        let prior=book.calendarStore
        do {
            try edit(&book)
            guard store() else {
                book.calendarStore=prior
                message="Couldn’t save this calendar change. Check device storage and try again."
                return false
            }
            message=""
            return true
        } catch {
            book.calendarStore=prior
            explain(error)
            return false
        }
    }

    @discardableResult
    func scheduleEntries(_ changes:[AgendaCommand])->Bool {
        guard !changes.isEmpty,changeAgenda({draft in
            for change in changes {try draft.schedule(change)}
        }) else {return false}
        if session != nil {Task {await refresh(quiet:true)}}
        return true
    }

    private func flushAgenda(_ session:Session,_ manual:Bool) async throws {
        for _ in 0..<12 {
            guard session==self.session,!locked,stored,!Task.isCancelled,let pending=book.agenda.retry(for:account,eligible:{book.canDeliver($0.id,manual:manual)}) else {return}
            do {
                try await sendQueued(pending.call,id:pending.id,session:session){book,reply in
                    try book.acceptCalendar(pending,reply:reply)
                }
                guard session==self.session,!locked else {return}
                let files=Set(account?.library?.files?.map(\.file) ?? [])
                photos=photos.filter{files.contains(String($0.key.prefix(while:{$0 != "@"})))}
                offline=false
                store()
            } catch let CarryIssue.service(code,reason) {
                guard self.session==session,!locked else {return}
                let review=["changed","invalid","calendar","calendar_size","duplicate","id_reused","unavailable","closed","retired","version"]
                guard review.contains(code),let i=book.agenda.queue.firstIndex(of:pending) else {
                    throw CarryIssue.service(code,reason)
                }
                // Keep the exact submitted command and all edits based on it.
                // Other, independent items can still sync.
                book.agenda.queue[i].problem=reason
                guard store() else {return}
                if code=="changed" {
                    let current=try await submit(Call(action:"read"),session)
                    guard self.session==session,!locked else {return}
                    try update(current,for:session)
                }
            }
        }
    }

    func resolveCalendar(_ id:String,resolution:AgendaResolution)->Bool {
        guard !busy,let account,changeAgenda({draft in
            try draft.resolveCalendar(id,resolution:resolution,for:account)
        }) else {return false}
        Task {await refresh(quiet:true)}
        return true
    }

    func undoCalendar(_ series:AgendaSeries,companion:String?=nil) async {
        guard !locked,stored,let last=series.last else {return}
        if let check=calendarRefresh {
            let expected=session
            await check.value
            guard !Task.isCancelled,panel == .calendar,self.session==expected,!locked,stored else {return}
        }
        guard !busy else {
            message=String(localized:"Another change is saving. Try Undo again when it finishes.")
            return
        }
        guard book.events.contains(series),!book.agenda.queue.contains(where:{$0.projected.id==series.id}) else {
            message=String(localized:"This event changed. Check the latest schedule before using Undo.")
            return
        }
        let command=AgendaCommand(kind:.undo,id:series.id,space:series.space,version:series.version,change:last,companion:companion)
        guard let session else {scheduleEntries([command]);return}
        busy=true
        defer {busy=false}
        do {
            let op=newID()
            let reply=try await submit(AgendaCall(owner:session.owner,operation:op,command:command),session)
            guard self.session==session,!locked,reply.receipt?.operation==op,
                  reply.receipt?.calendar==series.id,reply.receipt?.space==series.space,
                  reply.receipt?.calendarVersion==series.version+1 else {throw CarryIssue.unconfirmed}
            try update(reply,for:session)
            message=""
        } catch {
            if self.session==session {explain(error)}
        }
    }
}

extension Desk {
    func showFocus(_ item:AgendaOccurrence?=nil) {
        timerWindow=nil
        focusSelection=item
        panel = .focus
    }
    // A failed write must not change the owner's clock or start a second
    // activity in a different window.
    @discardableResult
    func changeBook(clearMessage:Bool=true,_ edit:(inout Notebook)throws->Void)->Bool {
        guard !locked,stored else {return false}
        let prior=book
        do {
            try edit(&book)
            guard store() else {
                book=prior
                message="Couldn’t save this change. Check device storage and try again."
                return false
            }
            if clearMessage {message=""}
            return true
        } catch {
            book=prior
            explain(error)
            return false
        }
    }
    // A window may have been closed with a paused local timer or a start
    // waiting for sync. Use its protected notebook, never a second clock file.
    // Live scenes take precedence over their own file while a write is pending.
    private func otherTimer() throws ->WindowSlot? {
        let scenes=others.filter{$0.files.window != files.window && $0.session==session && !$0.locked}
        if let scene=scenes.first(where:{book.blockedByTimer(in:$0.book)}) {
            return WindowSlot(id:scene.files.window)
        }
        let open=Set(scenes.map{WindowSlot(id:$0.files.window)})
        for slot in try files.otherWindows(session) where !open.contains(slot) {
            let saved=try files.atWindow(slot.id).read(session)
            if book.blockedByTimer(in:saved) {return slot}
        }
        return nil
    }

    func canOpenTimer(_ slot:WindowSlot)->Bool {
        guard !locked,stored,session?.expired != true,timerWindow==slot,
              (try? otherTimer())==slot else {
            timerWindow=nil
            return false
        }
        return true
    }

    func typeInFocus(_ timer:FocusRecord,progress:String?=nil,next:String?=nil) {
        guard !locked,session?.expired != true,book.writeFocusDraft(timer,progress:progress,next:next) else {return}
        store()
    }
    func keepNextStep(_ request:FocusNextStep)->Bool {
        guard !busy,stored,!locked,session?.expired != true,book.nextStepProposal(request.draft)==request else {return false}
        return scheduleEntries([.mark(.open,request.task,next:request.draft.next)])
    }

    @discardableResult
    func focusControl(_ control:FocusControl)->Bool {
        guard !locked,stored,session?.expired != true else {return false}
        timerWindow=nil
        if control.kind.handoff && (offline || session==nil || busy) {
            message="Reconnect and sync to transfer a timer."
            return false
        }
        if control.kind == .start {
            do {
                if let slot=try otherTimer() {
                    timerWindow=slot
                    message="Return to the focus timer in your other window."
                    return false
                }
            } catch {
                message="Couldn’t check the timer in another window. Check device storage and try again."
                return false
            }
        }
        guard changeBook({try $0.controlFocus(control)}) else {return false}
        if session != nil {Task {await refresh(quiet:true)}}
        return true
    }
    private func flushFocus(_ session:Session,_ manual:Bool) async throws {
        for _ in 0..<24 {
            guard session==self.session,!locked,stored,!Task.isCancelled,
                  let pending=book.focus.waiting.first,pending.problem==nil,pending.device==account?.device,
                  book.canDeliver(pending.id,manual:manual) else {return}
            if let start=pending.call.command.program,book.agenda.queue.contains(where:{$0.projected.id==start.entry}) {return}
            do {
                try await sendQueued(pending.call,id:pending.id,session:session){book,reply in
                    try book.acceptFocus(pending,reply:reply)
                }
                guard session==self.session,!locked else {return}
                offline=false
                store()
            } catch let CarryIssue.service(code,reason) {
                guard session==self.session,!locked else {return}
                guard ["focus","changed","invalid","duplicate","id_reused","unavailable","closed","retired","version"].contains(code),
                      book.focus.waiting.first==pending else {throw CarryIssue.service(code,reason)}
                book.focus.waiting[0].problem=reason
                guard store() else {return}
                let current=try await submit(Call(action:"read"),session)
                guard session==self.session,!locked else {return}
                try update(current,for:session)
                return
            }
        }
    }
}

extension Desk {
    var shortInbox:DeviceInbox {DeviceInbox(session:session,root:files.directory)}
    func prepareQuestion(_ thread:Discussion,_ message:Discussion.Message,note:String?,voice:Bool=false) {
        guard let account,let n=book.note(note),let block=thread.anchor["block"]?.string,
              n.revision==thread.anchor["revision"]?.integer,!thread.resolved,
              !message.current.isEmpty,let item=ShortItem(account:account,note:n,block:block,format:.explanation,
                  prompt:String(message.current.prefix(500)),seconds:240,question:["id":.string(thread.id),
                    "message":.string(message.id),"version":.int(thread.version)]) else {
            self.message="Open the latest passage before preparing this question."
            return
        }
        if voice {startVoice(item);return}
        if changeBook({draft in
            draft.spare.items.removeAll{$0.question==item.question}
            draft.spare.items.insert(item,at:0)
        }) {panel = .spare}
    }
    // Spare Five and quick capture share an account's device inbox. Keep
    // attached answers out of the unfiled list, even in another window.
    func attachedAnswers()throws->Set<String> {
        guard !locked else {throw CarryIssue.wrongAccount}
        guard let session else {return []}
        var linked=book.spare.recordings
        let scenes=others.filter{$0.files.window != files.window && $0.session==session && !$0.locked}
        for scene in scenes {linked.formUnion(scene.book.spare.recordings)}
        let live=Set(scenes.map{WindowSlot(id:$0.files.window)})
        for slot in try files.otherWindows(session) where !live.contains(slot) {
            let saved=try files.atWindow(slot.id).read(session)
            guard saved.owner==book.owner else {throw CarryIssue.wrongAccount}
            linked.formUnion(saved.spare.recordings)
        }
        return linked
    }

    @discardableResult
    func editShortWork(_ id:String,session run:String,_ change:(inout ShortTurn)->Void)->Bool {
        guard !locked,session?.expired != true,let active=book.spare.active,active.id==run,let i=active.current,
              active.turns[i].id==id,active.turns[i].item.visible(in:book) else {return false}
        return changeBook{change(&$0.spare.runs[0].turns[i])}
    }
    func shortAnswer(_ id:String,session run:String,includeRecording:Bool) {
        let inbox=shortInbox
        guard !locked,session?.expired != true,book.spare.active?.id==run else {return}
        guard changeBook({draft in
            var body:CaptureBody?
            if includeRecording {
                guard let turn=draft.spare.active?.turns.first(where:{$0.id==id}),let key=turn.recording,
                      let url=inbox.shortRecording(key) else {throw CarryIssue.storage}
                guard inbox.owner==draft.account?.owner else {throw CarryIssue.wrongAccount}
                let original=try PickedSource.read(url)
                body=CaptureBody(kind:"file",text:"",original:.init(name:"Answer.m4a",bytes:original.bytes.count,data:original.bytes))
            }
            try draft.submitShortWork(id,audio:body)
        }) else {return}
        Task {await refresh(quiet:true)}
    }
    func retryAnswer(_ id:String) {
        guard !locked,!busy,let account,let i=book.spare.pending.firstIndex(where:{$0.id==id}),
              account.owner==book.spare.pending[i].owner,
              account.spaces.contains(where:{$0.id==book.spare.pending[i].space}) else {return}
        if changeBook({draft in
            draft.spare.pending[i].device=account.device
            draft.spare.pending[i].problem=nil
            draft.ledger.entries[id]?.held=false;draft.ledger.entries[id]?.retry=nil
            if let clip=draft.spare.pending[i].clip,let c=draft.clips.firstIndex(where:{$0.id==clip}),
               draft.clips[c].call.command?.space==draft.spare.pending[i].space {
                draft.localCaptures?[c].device=account.device
                draft.localCaptures?[c].problem=nil
                if let id=draft.clips[c].call.operation {draft.ledger.entries[id]?.held=false;draft.ledger.entries[id]?.retry=nil}
            }
        }) {Task {await refresh()}}
    }

    private func flushShortWork(_ session:Session,_ manual:Bool) async throws {
        for waiting in book.spare.pending.filter({book.canDeliver($0.id,manual:manual) && $0.problem==nil && $0.device==account?.device}).prefix(6) {
            guard session==self.session,!locked,stored,!Task.isCancelled else {return}
            guard waiting.problem==nil,waiting.device==account?.device,waiting.owner==account?.owner else {continue}
            if let clip=waiting.clip,book.clips.contains(where:{$0.id==clip}) {continue}
            do {
                try await sendQueued(waiting.call,id:waiting.id,session:session){book,reply in
                    try book.acceptShortWork(waiting,reply:reply)
                }
                guard session==self.session,!locked else {return}
                store()
            } catch let CarryIssue.service(code,reason) {
                guard self.session==session,!locked else {return}
                guard !["wrong_owner","signed_out"].contains(code),book.ledger.entries[waiting.id]?.retryAllowed != true,
                      let i=book.spare.pending.firstIndex(of:waiting) else {
                    throw CarryIssue.service(code,reason)
                }
                book.spare.pending[i].problem=reason
                if !store() {return}
            }
        }
    }
}

extension Desk {
    private func flushAlerts(_ session:Session,_ manual:Bool) async throws {
        for _ in 0..<12 {
            guard session==self.session,!locked,stored,!Task.isCancelled,let account,
                  let pending=book.alertJournal.next(account,eligible:{alert in
                      book.canDeliver(alert.id,manual:manual) &&
                      alert.call.command.items?.contains(where:{ref in book.agenda.queue.contains{$0.projected.id==ref.id}}) != true
                  }) else {return}
            do {
                try await sendQueued(pending.call,id:pending.id,session:session){book,reply in
                    try book.acceptAlert(pending,reply:reply)
                }
                guard session==self.session,!locked else {return}
                store()
            } catch let CarryIssue.service(code,reason) {
                guard session==self.session,!locked else {return}
                guard ["changed","unavailable","closed","limit","invalid","version","retired","id_reused"].contains(code),
                      let index=book.alertJournal.queue.firstIndex(of:pending) else {throw CarryIssue.service(code,reason)}
                book.alertJournal.queue[index].problem=reason
                guard store() else {return}
                let reply=try await submit(Call(action:"read"),session)
                guard self.session==session,!locked else {return}
                try update(reply,for:session)
            }
        }
    }
    func showAlerts(_ id:String?=nil,group:Set<AlertRef>=[]) {
        alertSelection=id
        if id==nil {selectedAlertGroup=group}
        panel = .alerts
    }
    @discardableResult func alertChange(_ change:AlertChange)->Bool {
        guard changeBook({try $0.changeAlerts(change)}) else {return false}
        if session != nil {Task {await refresh(quiet:true)}}
        return true
    }
    func reconcileDelivery() async {
        guard DeviceDelivery.available,files.window==nil,!locked,stored else {return}
        if deliveryRunning {deliveryRequested=true;return}
        deliveryRunning=true
        defer {
            deliveryRunning=false
            if deliveryRequested {deliveryRequested=false;Task {await reconcileDelivery()}}
        }
        let active=session
        let original=book.alertJournal
        var journal=original
        journal.settings=await DeviceDelivery.readPermissions(original.settings)
        guard !locked,active==session,stored,book.alertJournal.settings==original.settings,!Task.isCancelled else {return}
        var basis=book
        basis.alertJournal=journal
        let plan=AlertPlan(basis)
        guard let result=await DeviceDelivery.shared.reconcile(plan:plan,prior:journal),
              !locked,stored,active==session,book.alertJournal.settings==original.settings else {return}
        // A user can cancel or snooze while the system is processing a
        // request. Never publish or overwrite an action with that old report.
        guard book.alertJournal.queue==original.queue,book.alertJournal.local==original.local,
              book.alertJournal.trace==original.trace,book.alertJournal.trials==original.trials,
              book.account?.cursor==basis.account?.cursor,book.agenda.localItems==basis.agenda.localItems,
              book.agenda.queue==basis.agenda.queue,book.alertJournal.pushUntil==original.pushUntil,
              book.timer==basis.timer else {deliveryRequested=true;return}
        let before=original.report
        guard let report=result.report else {return}
        let changed=before?.permission != report.permission || before?.alarms != report.alarms || before?.gap != report.gap ||
            before?.next != report.next || before?.requests != report.requests
        guard changed || original.accepted != result.accepted || original.settings != result.settings ||
            original.warning != result.warning || before==nil || report.checked-(before?.checked ?? 0)>3600_000 else {return}
        let send=changed && account != nil && (result.settings.notifications || result.settings.alarms || before?.requests.isEmpty==false)
        let shared=plan.sharedReport(report)
        let ok=changeBook(clearMessage:false) {draft in
            draft.alertJournal.settings=result.settings
            draft.alertJournal.accepted=result.accepted
            draft.alertJournal.trace=result.trace
            draft.alertJournal.report=report
            draft.alertJournal.warning=result.warning
            if send {try draft.changeAlerts(.init(kind:.window,report:shared))}
        }
        if ok && send {Task {await refresh(quiet:true)}}
    }
}

extension Desk {
    var voiceInbox:DeviceInbox {DeviceInbox(session:session,root:files.directory,voice:true)}
    var voiceIndex:[VoiceIndex] {(account?.library?.voice ?? []).filter{$0.available(book)}}
    func showVoice(id:String?=nil,note:String?=nil,space:String?=nil) {
        guard !locked,account != nil else {return}
        voiceSelection=id;voiceNote=note;voiceSpace=space ?? book.note(note)?.space
        panel = .voice
    }
    @discardableResult
    func startVoice(_ item:ShortItem)->Bool {
        guard changeBook({draft in
            let answer=try VoiceDraft(item,in:draft)
            guard draft.voice(item.id)==nil else {throw CarryIssue.unconfirmed}
            draft.voiceDrafts.insert(answer,at:0)
        }) else {return false}
        showVoice(id:item.id,note:item.note,space:item.space)
        return true
    }
    @discardableResult
    func editVoice(_ id:String,_ change:(inout VoiceDraft)throws->Void)->Bool {
        changeBook {draft in
            guard let i=draft.voices?.firstIndex(where:{$0.id==id && $0.item.owner==draft.owner}) else {throw CarryIssue.wrongAccount}
            try change(&draft.voices![i])
        }
    }
    func sendVoice(_ id:String,linked:VoiceTurn?=nil) async {
        guard let draft=book.voice(id),let session,let account,!busy,!locked else {return}
        busy=true
        defer {busy=false}
        do {
            let frozen=try draft.proposal(in:book,linked:linked)
            guard editVoice(id,{$0.pending=frozen}) else {return}
            let call=DecisionCall(owner:account.owner,operation:frozen.operation,space:draft.item.space,command:frozen.command)
            try await deliverDecision(call,session)
            guard let key=decisionID,self.session==session,self.account?.owner==account.owner,book.voice(id)?.pending==frozen,
                  decisions.contains(where:{$0.id==key && $0.proposal["answer"]?.object["item"]?.string==id}) else {throw CarryIssue.unconfirmed}
            if editVoice(id,{$0.pending=nil;$0.turn.decision=key}) {inbox(key)}
        } catch {
            guard self.session==session,!locked else {return}
            // Keep the original operation after a lost receipt. An explicit refusal
            // leaves the draft editable for correction or comparison.
            if case let CarryIssue.service(code,_)=error,
               ["version","closed","invalid","unavailable","retired","stale","changed","decision","source"].contains(code) {
                editVoice(id){$0.pending=nil}
            }
            explain(error)
        }
    }
    func voicePost(_ call:VoiceCall) async->VoiceResponse? {
        guard let session,session.owner==call.owner,account?.owner==call.owner,!locked,stored,
              account?.spaces.contains(where:{$0.id==call.space})==true else {return nil}
        let meter=ServiceMeasure()
        defer {
            if self.session==session,!locked {book.ledger.count("Voice answers",meter.value);store()}
        }
        do {
            if book.ledger.unmetered && !TransferPath.shared.wifi {throw CarryIssue.service("wifi","Connect to Wi-Fi to use connected speech.")}
            let reply=try await Service.shared.post(call,at:session.origin,token:session.token,measure:meter,unmetered:book.ledger.unmetered)
            guard self.session==session,!locked,!Task.isCancelled else {return nil}
            guard let result=reply.voice,result.operation==call.command["operation"]?.string else {throw CarryIssue.unconfirmed}
            if let turn=result.turn {
                guard turn.info.id==call.turn,turn.info.space==call.space,turn.info.available(book),
                      book.voice(call.turn).map({turn.matches($0)}) != false else {throw CarryIssue.unconfirmed}
            } else if result.deleted != true {throw CarryIssue.unconfirmed}
            if call.command.kind != "read" {Task {await self.refresh(quiet:true)}}
            return result
        } catch {
            if self.session==session,!locked,!Task.isCancelled {explain(error)}
            return nil
        }
    }
}

extension Desk {
    func showOffice(_ location:OfficeLocation = .index,space:String?=nil) {
        guard !locked,account != nil else {return}
        officeSpace=space ?? self.space?.id ?? account?.spaces.first?.id
        officeTarget=location;panel = .office
    }
    func officeCommand(_ command:SectionBlock) async->OfficeReply? {
        guard let session,!session.expired,!locked,stored,let account,account.owner==session.owner else {return nil}
        let call=OfficeCall(owner:session.owner,command:command)
        let meter=ServiceMeasure()
        defer {
            if self.session==session,!locked {book.ledger.count("Office hours",meter.value);store()}
        }
        do {
            if book.ledger.unmetered && !TransferPath.shared.wifi {throw CarryIssue.service("wifi","Connect to Wi-Fi to check office hours.")}
            let reply=try await Service.shared.post(call,at:session.origin,token:session.token,measure:meter,unmetered:book.ledger.unmetered)
            guard self.session==session,!session.expired,self.account?.device==account.device,!Task.isCancelled,!locked else {return nil}
            guard let page=reply.office,let current=self.account,page.accepts(call,account:current) else {throw CarryIssue.unconfirmed}
            message=""
            return page
        } catch {
            if self.session==session,!locked,!Task.isCancelled {explain(error)}
            return nil
        }
    }
    func showMemory(space:String?=nil) {
        guard !locked,account != nil else {return}
        memorySpace=space ?? self.space?.id ?? account?.spaces.first?.id
        panel = .memory
    }
    func memoryCommand(_ call:MemoryCall) async->MemoryPage? {
        guard let session,!session.expired,!locked,stored,let original=account,call.owner==session.owner,original.owner==call.owner else {return nil}
        let meter=ServiceMeasure()
        defer {
            if self.session==session,!locked {book.ledger.count("Project memory",meter.value);store()}
        }
        do {
            if book.ledger.unmetered && !TransferPath.shared.wifi {throw CarryIssue.service("wifi","Connect to Wi-Fi to check the originals.")}
            let reply=try await Service.shared.post(call,at:session.origin,token:session.token,measure:meter,unmetered:book.ledger.unmetered)
            guard self.session==session,!locked,!Task.isCancelled else {return nil}
            guard !session.expired,var value=reply.memory,value.device==original.device,
                  value.owner==session.owner else {throw CarryIssue.unconfirmed}
            if value.results != nil {
                // A read can record use of a fact or a search allowance. Catch
                // up to that transaction once, without resending a paid query.
                // A legacy response must still match the starting cursor.
                if let target=value.workspaceCursor,target != book.account?.cursor {
                    guard !busy,stored,book.ledger.offer?.matches(original) != true else {throw CarryIssue.unconfirmed}
                    do {
                        let changes=try await updates(session)
                        guard !Task.isCancelled,!locked,!busy,session==self.session else {return nil}
                        if changes.unchanged != true {try update(changes,for:session)}
                    } catch CarryIssue.unconfirmed where book.account?.cursor==target {
                        // A simultaneous panel refresh reached this same version.
                    }
                }
                value.workspaceCursor=value.workspaceCursor ?? original.cursor
            }
            guard self.session==session,!session.expired,!locked,stored,!Task.isCancelled,
                  value.answers(call,in:book) else {
                throw CarryIssue.service("changed","The sources changed. Refresh and check again.")
            }
            if book.account?.library==nil {book.account?.library=ProjectLibrary(closed:[],activity:[])}
            book.account?.library?.memory=value.catalog
            book.applyMemoryPrivacy()
            message=""
            return value
        } catch {
            if self.session==session,!locked,!Task.isCancelled {explain(error)}
            return nil
        }
    }
    func openMemory(_ result:MemoryResult,from page:MemoryPage) {
        guard !locked,stored,session?.expired==false,session?.owner==page.owner,page.usable(in:book),
              let result=page.results?.first(where:{$0.proof==result.proof}),
              let note=result.hit.note,book.draft(note)==nil else {
            message="Save your current changes and check the original again."
            return
        }
        if let thread=result.hit.thread {
            select(note);focusedDiscussion=thread;panel = .feedback
        } else {
            let hit=result.hit
            openSection(note:note,revision:hit.revision,block:hit.block,start:hit.start,end:hit.end)
        }
    }
}

extension Desk {
    var lectureInbox:DeviceInbox {DeviceInbox(session:session,root:files.directory,lectures:true)}
    func showLecture(marker:String?=nil,note:String?=nil) {
        guard !locked,account != nil else {return}
        lectureSelection=marker
        lectureNote=note ?? book.localMoment(marker)?.note ?? book.marker(marker)?.note ?? book.current?.id
        panel = .lecture
    }
    func instantMoment(_ note:Note) {
        let sheet=book.activePage
        let region=sheet.map {LectureValue.Region(page:$0.id,stamp:$0.stamp,x:0,y:0,width:1000,height:1000)}
        let page=sheet.flatMap{p in book.visiblePages.firstIndex(where:{$0.id==p.id}).map{$0+1}}
        var id:String?
        let selected=book.selectedLecturePassage(note)
        if changeBook({id=try $0.markMoment(note:note.id,at:0,passage:selected,ink:region,page:page)}) {
            showLecture(marker:id,note:note.id)
        }
    }
    func editMoment(_ id:String,change:(inout LectureDraft)throws->Void) {
        changeBook {b in
            guard let index=b.school.local.firstIndex(where:{$0.id==id}),b.waitingLesson(id)==nil else {throw CarryIssue.unconfirmed}
            let prior=b.school.local[index]
            try change(&b.school.local[index])
            b.school.local[index].trackWindowChange(from:prior)
        }
    }
    func reviseMoment(_ v:LectureMarker) {
        changeBook {b in
            guard let n=b.note(v.note),n.space==v.space,b.waitingLesson(v.id)==nil,b.localMoment(v.id)==nil else {throw CarryIssue.unconfirmed}
            var copy=v.value
            if n.revision != v.value.revision {copy.revision=n.revision;copy.ink=nil;copy.passage=nil}
            b.school.local.append(LectureDraft(id:v.id,space:v.space,note:v.note,version:v.version,value:copy,
                recording:b.school.recordings[v.id]))
        }
    }
    func saveMoment(_ draft:LectureDraft,explain:Bool) {
        if changeBook({try $0.queueMoment(draft,explain:explain)}) {Task {await refresh(quiet:true)}}
    }
    func postMoment(_ item:LectureMarker,_ kind:String,_ fields:SectionBlock=[:]) {
        var cmd=fields
        cmd["kind"] = .string(kind);cmd["marker"] = .string(item.id);cmd["version"] = .int(item.version)
        if changeBook({try $0.queueLesson(space:item.space,note:item.note,command:cmd)}) {Task {await refresh(quiet:true)}}
    }
    func retryLesson(_ pending:LessonPost) {
        guard pending.call.owner==account?.owner,let device=account?.device else {return}
        if changeBook({b in
            guard let i=b.school.pending.firstIndex(of:pending) else {throw CarryIssue.unconfirmed}
            b.school.pending[i].device=device;b.school.pending[i].problem=nil
            b.ledger.entries[pending.id]?.held=false;b.ledger.entries[pending.id]?.retry=nil
        }) {Task {await refresh()}}
    }
    private func flushTools(_ session:Session,_ manual:Bool) async throws {
        for post in book.toolQueue.filter({$0.problem==nil && $0.call.device==account?.device}).prefix(8) {
            guard self.session==session,!locked,stored,!Task.isCancelled else {return}
            guard post.call.owner==session.owner,book.canDeliver(post.id,manual:manual) else {continue}
            do {
                try await sendQueued(post.call,id:post.id,session:session){b,reply in try b.acceptTool(post,reply:reply)}
                guard self.session==session,!locked,store() else {return}
            } catch let CarryIssue.service(code,reason) {
                guard self.session==session,!locked else {return}
                guard !["wrong_owner","signed_out"].contains(code),book.ledger.entries[post.id]?.retryAllowed != true,
                      let index=book.toolQueue.firstIndex(where:{$0.id==post.id}) else {throw CarryIssue.service(code,reason)}
                book.toolQueue[index].problem=reason
                guard store() else {return}
            }
        }
    }
    private func flushPaper(_ session:Session,_ manual:Bool) async throws {
        for post in book.paperQueue.filter({$0.problem==nil && $0.device==account?.device}).prefix(6) {
            guard self.session==session,!locked,stored,!Task.isCancelled else {return}
            let photos=paperPhotos
            do {
                if let file=post.original,post.needsPhoto {
                    guard book.canDeliver(file.id,manual:manual) else {continue}
                    let data=try photos.read(file)
                    var photo=PickedSource(id:file.id,name:file.name,bytes:data)
                    photo.newFile=post.file
                    let upload=photo.call(owner:session.owner,space:post.call.space,previous:nil,encoding:"auto")
                    try await sendQueued(upload,id:file.id,session:session){b,reply in try b.acceptPaper(post,reply,upload:true)}
                    guard self.session==session,!locked,store() else {return}
                }
                guard let ready=book.paperQueue.first(where:{$0.id==post.id}),!ready.needsPhoto,
                      book.canDeliver(ready.id,manual:manual),!Task.isCancelled else {continue}
                try await sendQueued(ready.call,id:ready.id,session:session){b,reply in try b.acceptPaper(ready,reply,upload:false)}
                guard self.session==session,!locked,store() else {return}
                if let original=post.original,!book.paperQueue.contains(where:{$0.id==post.id}) {
                    do {try photos.discard(original)}
                    catch {message="Scan accepted. Couldn’t clear the device copy."}
                }
            } catch let CarryIssue.service(code,reason) {
                guard self.session==session,!locked else {return}
                let entry=book.paperQueue.first{$0.id==post.id}
                let transfer=entry?.needsPhoto==true ? post.original?.id ?? post.id:post.id
                guard !["wrong_owner","signed_out"].contains(code),book.ledger.entries[transfer]?.retryAllowed != true,
                      let i=book.paperQueue.firstIndex(where:{$0.id==post.id}) else {throw CarryIssue.service(code,reason)}
                book.paperQueue[i].problem=reason
                guard store() else {return}
            } catch let error as PickedSource.Problem {
                if let i=book.paperQueue.firstIndex(where:{$0.id==post.id}) {
                    book.paperQueue[i].problem=error.localizedDescription
                    guard store() else {return}
                }
            }
        }
    }
    private func flushLessons(_ session:Session,_ manual:Bool) async throws {
        for item in book.school.pending.filter({book.canDeliver($0.id,manual:manual) && $0.problem==nil && $0.device==account?.device}).prefix(8) {
            guard self.session==session,!locked,stored,!Task.isCancelled else {return}
            do {
                try await sendQueued(item.call,id:item.id,session:session){b,reply in try b.acceptLesson(item,reply)}
                guard self.session==session,!locked else {return}
                store()
            } catch let CarryIssue.service(code,reason) {
                guard self.session==session,!locked else {return}
                guard !["wrong_owner","signed_out"].contains(code),book.ledger.entries[item.id]?.retryAllowed != true,
                      let i=book.school.pending.firstIndex(of:item) else {throw CarryIssue.service(code,reason)}
                book.school.pending[i].problem=reason
                guard store() else {return}
            }
        }
    }
    func attachLectureClip(_ id:String) async {
        guard let draft=book.localMoment(id),let active=account,let key=draft.recording,let source=lectureInbox.shortRecording(key),
              let record=book.school.clips.first(where:{$0.id==key && $0.note==draft.note && $0.space==draft.space}) else {return}
        do {
            let file=try PickedSource.read(source)
            let hash=file.bytes.sha256
            guard record.checksum==nil || record.checksum==hash else {throw CarryIssue.unconfirmed}
            guard changeBook({b in
                guard let i=b.school.clips.firstIndex(of:record) else {throw CarryIssue.unconfirmed}
                b.school.clips[i].checksum=hash
            }) else {return}
            var picked=PickedSource(id:record.operation,name:"Lecture.m4a",bytes:file.bytes)
            picked.newFile=record.file
            if book.ledger.unmetered && !TransferPath.shared.wifi {throw CarryIssue.service("wifi","Connect to Wi-Fi to send the recording.")}
            let input=picked.call(owner:active.owner,space:draft.space,previous:nil,encoding:"auto")
            guard let response=await projectCall(input),response.receipt?.file==record.file,
                  let meta=account?.library?.files?.first(where:{$0.file==record.file && $0.space==draft.space && $0.digest==hash}),
                  self.account?.owner==active.owner,book.localMoment(id)?.recording==key else {return}
            editMoment(id){$0.value.audio=LectureValue.Audio(file:meta.file,revision:meta.revision)}
        } catch {explain(error)}
    }
}
