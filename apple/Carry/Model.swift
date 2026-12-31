import Foundation

func newID() -> String { UUID().uuidString.lowercased() }

// Keep unfamiliar blocks and extensions intact across offline snapshots.
enum Value: Codable, Equatable, Sendable {
    case null, bool(Bool), number(Decimal), string(String), list([Value]), object([String: Value])

    init(from decoder: Decoder) throws {
        let item = try decoder.singleValueContainer()
        if item.decodeNil() { self = .null }
        else if let v = try? item.decode(Bool.self) { self = .bool(v) }
        else if let v = try? item.decode(Decimal.self) { self = .number(v) }
        else if let v = try? item.decode(String.self) { self = .string(v) }
        else if let v = try? item.decode([Value].self) { self = .list(v) }
        else { self = .object(try item.decode([String:Value].self)) }
    }

    func encode(to encoder: Encoder) throws {
        var item = encoder.singleValueContainer()
        switch self {
        case .null: try item.encodeNil()
        case .bool(let v): try item.encode(v)
        case .number(let v): try item.encode(v)
        case .string(let v): try item.encode(v)
        case .list(let v): try item.encode(v)
        case .object(let v): try item.encode(v)
        }
    }
}

struct Space: Codable, Identifiable {
    let id,title:String
    var organization:Organization?
}
struct Device: Codable, Identifiable { let id, label: String; let seen: Int64 }
struct TextCount: Codable {
    let words, characters: Int
    var label: String {
        "\(words) \(words == 1 ? "word" : "words") · \(characters) \(characters == 1 ? "character" : "characters")"
    }
}
struct WorkerJob: Codable, Identifiable {
    let operation, note, state: String
    let revision: Int
    let saved: Bool
    var check: String?
    var running: Bool?
    var result: TextCount?
    var id: String { operation }
    var label: String {
        switch state {
        case "done": return "Completed"
        case "cancelled": return "Cancelled"
        case "waiting": return running == true ? "Counting" : (saved ? "Waiting to resume" : "Waiting")
        default: return "Unknown"
        }
    }
}
struct Worker: Codable {
    let status: String
    let checkedAt: Int64?
    var jobs: [WorkerJob]?
    var checks: String?
    var pendingCount: WorkerJob? {
        jobs?.first { $0.check != nil && $0.state == "waiting" }
    }
    var label: String {
        switch status {
        case "disabled": return "Not connected"
        case "waiting": return "Waiting for setup"
        case "provisioning": return "Setting up"
        case "waking": return "Waking up"
        case "capacity": return "Waiting for capacity"
        case "unavailable": return "Temporarily unavailable"
        case "retired": return "Disconnected"
        default: return status.capitalized
        }
    }
}
struct Note: Codable, Identifiable {
    let id, space, title: String
    let blocks: [[String:Value]]
    let revision: Int
    let updatedAt: Int64
    let updatedBy, device: String
    var pages: [InkPage]?
    var commands:[String]?
    var fromRevision:Int?
    var hasOriginals:Bool?

    func textBlock(_ id: String? = nil) -> (id:String, text:String)? {
        for block in blocks {
            if block["kind"] == .string("text"), case let .string(key) = block["id"],
               case let .string(body) = block["text"], id == nil || id == key {
                return (key,body)
            }
        }
        return nil
    }
}

struct Account: Codable {
    let version: Int
    let owner:String
    var name:String
    let device, identity, cursor: String
    let devices: [Device]
    let spaces: [Space]
    let notes: [Note]
    let reviews: [Review]
    let worker: Worker
    var library:ProjectLibrary?
    var offlineUntil:Int64?
    var syncTag:String?
}
struct Write: Codable, Equatable {
    var action = "save"
    var owner: String
    var operation = newID()
    var note = newID()
    var block = newID()
    var space: String
    var spaceTitle: String?
    var base = 0
    var title = ""
    var text = ""
    var source: [String:String]?
    var pages: [InkPage]?
    var blocks:[SectionBlock]?
    var commands:[String]?
    var needsPreview: Bool { pages?.contains(where: { $0.preview.isEmpty }) == true }
}
struct Review: Codable, Identifiable {
    let id, device, author, reason: String
    var member:String?
    let createdAt: Int64
    let write: Write
}
struct Receipt: Codable {
    let operation: String
    var at:Int64?
    let note, review: String?
    let revision: Int?
    var space:String?
    var decision:String?
    var calendar:String?
    var calendarVersion:Int?
    var focus:String?
    var focusVersion:Int?
    var tool:String?
    var toolVersion:Int?
    var pageBatch,paperScan:String?
    var paperVersion:Int?
    var practice:String?
    var practiceVersion:Int?
    var lecture:String?
    var lectureVersion:Int?
    var alertVersion:Int?
    var ignored:Bool?
    var clip:String?
    var preparation:String?
    var file,fileRevision:String?
}
struct SaveBase: Decodable {
    let note, block: String
    let revision: Int
    let title, text: String
    var blocks:[SectionBlock]?
}
struct Comparison:Decodable {
    let revision:Int
    let title:String
    let blocks:[SectionBlock]
}
struct Reply: Decodable {
    var serviceStatus:ServiceStatus?
    var support:SupportResponse?
    var accountInfo:AccountDetails?
    var removal:RemovalReceipt?
    var deviceRemoved:Bool?
    var personalCopy:PersonalCopy?
    var personalPart:PersonalPart?
    var office:OfficeReply?
    var memory:MemoryPage?
    var voice:VoiceResponse?
    var sync:SyncPatch?
    var syncOffer:SyncOffer?
    var upload:UploadStatus?
    var filePart:DownloadedPart?
    var packStatus:PackStatus?
    var applePush:PushReply?
    var portable:TransferReply?
    var clip:ClipViewData?
    var passage:FoundPassage?
    var results:SearchResults?
    var resume:ReturnPoint?
    var sharing:Participation?
    var sharePlan:SharePlan?
    var room:SharedRoom?
    var sourceFile:FileViewData?
    var boxSelection:BoxSelection?
    var boxCheck:BoxCheck?
    var comparison:Comparison?
    var saveBase: SaveBase?
    var token, message, code: String?
    var data: Account?
    var receipt: Receipt?
    var history: [Note]?
    var sessionExpiresAt:Int64?
    var accountHint:String?
    var identity:String?
    var unchanged: Bool?
    var changed:Bool?
    var versionNote:Note?
    var originals:MergeOriginals?
    var inventory:ProjectInventory?
    var project:SectionBlock?
}
struct Call: Encodable {
    let action: String
    var owner, operation, label, ticket, verifier, device, cursor: String?
    var note, space, title, previous, review, choice, copy, text, invitation: String?
    var mode, job: String?
    var base: Int?
    var everywhere: Bool?
    var purpose,destination,proof,command:String?
    var change:SectionBlock?
    var revision:Int?
    var before:Int?
    var document:Bool?
    var blocks:[SectionBlock]?
    var keepOriginals:Bool?
    var originals:Bool?
}
struct Selection: Codable, Equatable {
    var start = 0
    var length = 0

    func range(in text: String) -> NSRange {
        let count = text.utf16.count
        let offset = min(count, max(0,start))
        return NSRange(location:offset, length:min(count-offset, max(0,length)))
    }
}
struct Draft: Codable, Identifiable {
    var write: Write
    // From the first send until the matching receipt this operation is immutable.
    var pending: Write?
    // A new enrollment can show the owner's queue, but cannot send it without a choice.
    var queuedBy: String?
    var deliveryFailure:String?
    var changed = Date()
    var undo,redo:[[SectionBlock]]?
    var typing:String?
    var sectionSelection:[String:Selection]?
    // Local-only context for an offline draft when its source note disappears.
    var visibleSheetIDs:[String]?
    func paused(on device:String?) -> Bool {
        pending != nil && (queuedBy == nil || queuedBy != device)
    }
    var id: String { write.note }
}
struct Notebook: Codable {
    var version = 1
    var account: Account?
    var drafts: [Draft] = []
    var selected: String?
    var selections: [String:Selection] = [:]
    var readingPositions:[String:ReadingPosition]?
    var refreshed: Date?
    var pageSelection: [String:String]?
    var paperPositions: [String:[String:PaperPosition]]?
    var preferences: PenPreferences?
    var preferredPaper:Paper?
    var readingPages:[String:String]?
    var guestRegion:AccountPreferences?
    var bookmarks: [String:[PaperBookmark]]?
    var writing: [String:Bool]?
    var openDocument:String?
    var projectLocations:[String:ProjectLocation]?
    var study:StudyBook?
    var documentCursor:[String:SectionCursor]?
    var withdrawals:[Withdrawal]?
    var proposals:[Contribution]?
    var localCaptures:[QueuedClip]?
    var calendarStore:AgendaStore?
    var focusStore:FocusStore?
    var toolDrafts:[ToolDraft]?
    var toolStore:[ToolPost]?
    var paperStore:[PaperPost]?
    var paperHeld:[PaperHeld]?
    var schoolStore:SchoolJournal?
    var officeStore:OfficeJournal?
    var voices:[VoiceDraft]?
    var spareStore:ShortJournal?
    var alertStore:AlertJournal?
    var lastBar:[StudyPack]?
    var syncLog:SyncLedger?

    func note(_ id: String?) -> Note? { account?.notes.first { $0.id == id } }
    func draft(_ id: String?) -> Draft? { drafts.first { $0.id == id } }
    var selection: Selection { selections[selected ?? ""] ?? Selection() }
    var current: Note? { note(selected) }
    var savePaused: Bool { local?.paused(on:account?.device) == true }
    var canDiscard: Bool { local != nil && (local?.pending == nil || savePaused) }
    var countMode: String? {
        guard local == nil, let note = current, let worker = account?.worker, let mode = worker.checks,
              mode == "private" || mode == "simulation", worker.pendingCount == nil,
              let body = note.textBlock()?.text, !body.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty,
              worker.jobs?.contains(where:{ $0.check == mode && $0.note == note.id &&
                  $0.revision == note.revision && $0.result != nil }) != true else { return nil }
        return mode
    }
    var local: Draft? { draft(selected) }
    var title: String { local?.write.title ?? current?.title ?? "" }
    var text: String { local?.write.text ?? current?.textBlock()?.text ?? "" }
    var owner: String { account?.owner ?? "guest" }
    var canEdit: Bool { local != nil || current?.textBlock() != nil }

    mutating func add(space: Space? = nil, title: String = "", text: String = "") {
        let destination = space ?? account?.spaces.first
        let write = Write(owner:owner,space:destination?.id ?? newID(),spaceTitle:destination == nil ? "My notes" : nil,title:title,text:text)
        drafts.insert(Draft(write:write),at:0)
        selected = write.note
    }

    mutating func edit(title: String? = nil, text: String? = nil) {
        guard let selected else { return }
        if let text, let key=local?.write.block,local?.write.blocks != nil {
            updateSections(sections.map{$0.key==key ? $0.replacing(text) : $0},command:"edit",typing:key)
            if title==nil { return }
        }
        if local == nil, let n = current, let block = n.textBlock() {
            let change = Write(owner:owner,note:n.id,block:block.id,space:n.space,base:n.revision,title:n.title,text:block.text)
            drafts.insert(Draft(write:change),at:0)
        }
        guard let index = drafts.firstIndex(where: {$0.id == selected}) else { return }
        if let title { drafts[index].write.title = title }
        if let text { drafts[index].write.text = text }
        drafts[index].changed = Date()
    }

    // A draft can change after Save. Only the separately persisted payload is authorized for retry.
    var validDrafts: Bool {
        guard syncLog?.valid(account) != false,Set(offlinePacks.map(\.id)).count==offlinePacks.count,offlinePacks.allSatisfy({$0.belongs(to:account)}),
              validClips,validToolStore,calendarStore?.valid(for:account) != false,focusStore?.valid(for:account) != false,
              officeStore?.valid(account) != false,schoolStore?.valid(account) != false,validVoices,spareStore?.valid(for:account) != false,alertStore?.valid(for:account) != false else {return false}
        let pending=proposals ?? []
        guard Set(pending.map(\.id)).count==pending.count,
              pending.allSatisfy({$0.owner==account?.owner && $0.base>0 && $0.text.utf16.count<=100_000}) else {return false}
        return Set(drafts.map(\.id)).count == drafts.count &&
        Set(drafts.map { $0.write.operation }).count == drafts.count &&
        drafts.allSatisfy { draft in
            let edit = draft.write
            guard edit.owner == owner, edit.action == "save" else { return false }
            guard let sent = draft.pending else { return true }
            return account != nil && sent.owner == owner && sent.action == "save" &&
                sent.note == edit.note && sent.operation == edit.operation && (sent.block == edit.block || edit.blocks != nil) &&
                sent.space == edit.space && sent.base == edit.base
        }
    }

    func pendingSaves(for owner:String) throws -> [Write] {
        guard account?.owner == owner, validDrafts else { throw CarryIssue.wrongAccount }
        return drafts.filter { !$0.paused(on:account?.device) }
            .sorted { $0.changed < $1.changed }.compactMap(\.pending)
    }

    mutating func queue(prepareLater:Bool = false) -> Write? {
        guard let index = drafts.firstIndex(where: { $0.id == selected }),
              drafts[index].write.owner == account?.owner, validDrafts else { return nil }
        let value = drafts[index].pending ?? drafts[index].write
        guard prepareLater || !value.needsPreview else { return nil }
        drafts[index].queuedBy = account?.device
        drafts[index].deliveryFailure=nil
        if drafts[index].pending != nil { return value }
        drafts[index].pending = value
        return value
    }

    // Only the preview of an unsent, already persisted drawing may be filled in.
    mutating func preparePending(_ sent:Write, page:InkPage, image:Data) throws {
        guard !image.isEmpty,
              let index = drafts.firstIndex(where:{$0.id == sent.note}),
              let pending = drafts[index].pending, pending.operation == sent.operation,
              pending.owner == sent.owner, sent.owner == owner,
              let position = pending.pages?.firstIndex(of:page), page.preview.isEmpty else {
            throw CarryIssue.unconfirmed
        }
        drafts[index].pending?.pages?[position].preview = image
        if let live = drafts[index].write.pages?.firstIndex(where:{$0.id == page.id && $0.stamp == page.stamp}) {
            drafts[index].write.pages?[live].preview = image
        }
    }

    mutating func accept(_ snapshot: Account, receipt: Receipt? = nil, saveBase: SaveBase? = nil) throws {
        guard snapshot.version == 1, snapshot.owner == owner, validDrafts else { throw CarryIssue.wrongAccount }
        guard snapshot.canReplace(account) else {throw CarryIssue.unconfirmed}
        if let receipt {
            guard let index = drafts.firstIndex(where: { $0.pending?.operation == receipt.operation }),
                  let submitted = drafts[index].pending, !submitted.needsPreview, receipt.note == submitted.note,
                  (receipt.revision ?? 0) > 0 || receipt.review != nil else { throw CarryIssue.unconfirmed }
            let currentWrite = drafts[index].write
            let entry=delivery(submitted)
            try ledger.accept(entry,receipt)
            if currentWrite == submitted {
                drafts.remove(at:index)
            } else {
                // Preserve typing that happened in flight. Never fold later remote edits into its base.
                var next = currentWrite
                next.operation = newID()
                if let revision = receipt.revision {
                    // Do not submit pages already covered by the acknowledged operation.
                    next.pages?.removeAll { page in submitted.pages?.contains(page) == true }
                    if next.pages?.isEmpty == true { next.pages = nil }
                    next.base = revision
                    next.spaceTitle = nil
                    if submitted.base > 0, let accepted = snapshot.notes.first(where:{$0.id == submitted.note}) {
                        // A drawing may have been merged with typing on a different device.
                        // Carry forward untouched fields only from this exact receipt.
                        let replay = saveBase.flatMap { base in
                            base.note == submitted.note && base.block == submitted.block &&
                                base.revision == revision && accepted.revision > revision ? base : nil
                        }
                        if let local=next.blocks {
                            let prior=account?.notes.first { $0.id==submitted.note && $0.revision==submitted.base }
                            let sent=submitted.blocks ?? prior?.blocks.map {
                                $0.key==submitted.block ? $0.replacing(submitted.text) : $0
                            }
                            let actual = replay?.blocks ?? (accepted.revision==revision ? accepted.blocks : nil)
                            if let sent,let actual,let merged=rebaseSections(sent,actual,local),
                               let first=merged.first(where:{$0.kind=="text"}) {
                                let title=replay?.title ?? accepted.title
                                next.blocks=merged;next.block=first.key;next.text=first.bodyText
                                if submitted.title==next.title { next.title=title }
                                else if title != submitted.title { next.base=submitted.base }
                            } else { next.base=submitted.base }
                            drafts[index].undo=nil; drafts[index].redo=nil
                        } else if replay != nil || accepted.revision == revision,
                           let text = replay?.text ?? accepted.textBlock(submitted.block)?.text {
                            let title = replay?.title ?? accepted.title
                            let changedTitle = next.title != submitted.title
                            let changedText = next.text != submitted.text
                            if changedTitle && title != submitted.title.trimmingCharacters(in:.whitespacesAndNewlines)
                                || changedText && text != submitted.text {
                                next.base = submitted.base
                            } else {
                                if !changedTitle { next.title = title }
                                if !changedText { next.text = text }
                            }
                        } else if accepted.revision > revision {
                            // An older service may omit the original acknowledged fields.
                            next.base = submitted.base
                        }
                    }
                }
                drafts[index].write = next
                drafts[index].pending = nil
                drafts[index].queuedBy = nil
            }
        }
        if let note = selected, writing?[note] == nil,
           let previous = current, let next = snapshot.notes.first(where:{$0.id == note}),
           previous.pages != next.pages && !text.isEmpty {
            setWriting(false)
        }
        let previousZone=account?.library?.profile?.values.zone
        account = snapshot
        if let zone=snapshot.library?.profile?.values.zone,zone != previousZone {
            calendarStore?.zone=nil
        }
        applyMemoryPrivacy()
        reconcileAlertDevice()
        anchorFocus()
        pruneLocations()
        if let saved = bookmarks {
            let available = Set(snapshot.notes.map(\.id) + drafts.map(\.id))
            bookmarks = saved.filter { available.contains($0.key) }
        }
        if let positions = paperPositions {
            let available = Set(snapshot.notes.map(\.id) + drafts.map(\.id))
            paperPositions = positions.filter { available.contains($0.key) }
        }
        refreshed = Date()
        // A deleted selection stays unavailable until its reader chooses another note.
        if selected == nil { selected = drafts.first?.id ?? snapshot.notes.first?.id }
        else if local == nil && current == nil { openDocument=nil }
    }
}

enum CarryIssue: Error, LocalizedError {
    case ink, wrongAccount, unconfirmed, offline, storage, invalidOrigin, cancelled, expired
    case service(String,String)
    var errorDescription: String? {
        switch self {
        case .ink: return "The original drawing is safe. Carry couldn’t prepare the page. Retry before saving it to your workspace."
        case .wrongAccount: return "Open this draft with its original account."
        case .unconfirmed: return "No matching receipt yet. Your draft is still here. Retry when connected."
        case .offline: return "Can’t reach Carry. You can keep writing on this device."
        case .storage: return "Couldn’t open the device store. Your saved files are untouched."
        case .invalidOrigin: return "Sign-in isn’t available in this build. You can still write notes on this device."
        case .cancelled: return "Carry sign-in cancelled. Your drafts are still here."
        case .expired: return "Carry couldn’t confirm this sign-in. Tap Sign in to try again."
        case .service(_,let message): return message
        }
    }
}
extension String {
    var noteTitle: String { trimmingCharacters(in:.whitespacesAndNewlines).isEmpty ? "Untitled note" : self }
}
extension Int64 {
    var asDate: Date { Date(timeIntervalSince1970:Double(self)/1000) }
}
