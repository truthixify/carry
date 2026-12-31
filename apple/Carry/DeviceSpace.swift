import Foundation

struct RemovableExtras:Identifiable,Equatable {
    let id,owner,device:String
    let sequence:Int
    let items:[PackEntry]
    let bytes:Int
}

struct DeviceSpace {
    let owner,device:String
    let measured:Date
    var available:Int64?
    var notebook=0
    var imports=0
    var recordings=0
    var recordingCount=0
    var readings=0
    var partials=0
    var shared=0
    var extras=[RemovableExtras]()
    var removable:Int {extras.reduce(0){$0+$1.bytes}}
    var incomplete=false

    private static func size(_ file:URL)throws->Int {
        guard FileManager.default.fileExists(atPath:file.path) else {return 0}
        let info=try file.resourceValues(forKeys:[.fileSizeKey,.isRegularFileKey,.isSymbolicLinkKey])
        guard info.isRegularFile==true,info.isSymbolicLink != true,let size=info.fileSize,size>=0 else {throw CarryIssue.storage}
        return size
    }

    init(_ book:Notebook,store:DeviceStore,session:Session?,now:Date=Date())throws {
        guard session?.owner==book.account?.owner,session?.expired != true else {throw CarryIssue.wrongAccount}
        owner=book.owner;device=book.focusDevice;measured=now
        let capacity=try? store.directory.resourceValues(forKeys:[.volumeAvailableCapacityForImportantUsageKey,.volumeAvailableCapacityKey])
        available=capacity?.volumeAvailableCapacityForImportantUsage ?? capacity?.volumeAvailableCapacity.map(Int64.init)
        do {notebook=try Self.size(store.notebookLocation(session))}
        catch {incomplete=true}
        // Inspect only the current owner's recognized files. No traversal
        // into other users, Files imports outside the app, or live requests.
        for inbox in [DeviceInbox(session:session,root:store.directory),
                      DeviceInbox(session:session,root:store.directory,voice:true),
                      DeviceInbox(session:session,root:store.directory,lectures:true)] {
            guard FileManager.default.fileExists(atPath:inbox.folder.path) else {continue}
            do {
                guard try inbox.folder.resourceValues(forKeys:[.isSymbolicLinkKey]).isSymbolicLink != true else {throw CarryIssue.storage}
                let files=try FileManager.default.contentsOfDirectory(at:inbox.folder,includingPropertiesForKeys:nil)
                for file in files where UUID(uuidString:file.deletingPathExtension().lastPathComponent) != nil {
                    if file.pathExtension=="data" {imports+=try Self.size(file)}
                    if inbox.owns(file) {recordings+=try Self.size(file);recordingCount+=1}
                }
            } catch {incomplete=true}
        }
        guard let session,store.window==nil else {return}
        let vault=PackFiles(session,root:store.directory)
        guard FileManager.default.fileExists(atPath:vault.folder.path) else {return}
        guard try vault.folder.resourceValues(forKeys:[.isSymbolicLinkKey]).isSymbolicLink != true else {throw CarryIssue.storage}
        let packs=book.offlinePacks.filter{$0.owner==book.owner && $0.state != .removed}
        let uses=Dictionary(packs.flatMap{$0.entries.map{($0.key,1)}},uniquingKeysWith:+)
        let protected:Set<String>
        do {protected=try store.protectedReadings(for:book,session:session)}
        catch {incomplete=true;return}
        var measured=Set<String>()
        for pack in packs {
            var bytes=0,items=[PackEntry]()
            let eligible=pack.current(book,at:now) && pack.state != .preparing && pack.belongs(to:book.account)
            for item in pack.entries {
                do {
                    let file=try Self.size(vault.original(item))
                    if measured.insert(item.key).inserted {
                        readings+=file
                        if uses[item.key,default:0]>1 {shared+=file}
                    }
                    let part=try Self.size(vault.partial(item,pack:pack.id))
                    partials+=part
                    guard eligible,!item.required,uses[item.key]==1,!protected.contains(item.id),
                          pack.options.extra.contains(item.meta.file),file+part>0 else {continue}
                    bytes+=file+part
                    items.append(item)
                } catch {incomplete=true}
            }
            if bytes>0 {
                extras.append(RemovableExtras(id:pack.id,owner:owner,device:device,sequence:pack.sequence,items:items,bytes:bytes))
            }
        }
    }
}

extension DeviceStore {
    func protectedReadings(for book:Notebook,session:Session)throws->Set<String> {
        guard session.owner==book.owner,window==nil else {throw CarryIssue.wrongAccount}
        var held=book.protectedReadings
        for slot in try otherWindows(session) {
            let sibling=try atWindow(slot.id).read(session)
            guard sibling.account?.owner==session.owner else {throw CarryIssue.storage}
            held.formUnion(sibling.protectedReadings)
        }
        return held
    }
}

extension Notebook {
    var protectedReadings:Set<String> {
        var reserved=Set<String>()
        for draft in drafts {
            for write in [draft.write,draft.pending].compactMap({$0}) {
                reserved.formUnion(delivery(write).references)
            }
        }
        for entry in ledger.entries.values where entry.confirmed==nil {reserved.formUnion(entry.references)}
        if let shelf=study {
            for citation in shelf.citations.values {reserved.insert(citation.source.file+"@"+citation.source.revision)}
            for pack in offlinePacks where pack.owner==owner {
                for item in pack.entries where shelf.marks[StudySource(item.meta).id]?.isEmpty==false {
                    reserved.insert(item.id)
                }
            }
        }
        return reserved
    }
}

extension Desk {
    // The confirmation is a snapshot. Recompute membership, byte counts
    // and protected references immediately before committing the change.
    @discardableResult
    func removeReviewedExtras(_ choice:RemovableExtras) async ->Bool {
        guard !locked,stored,files.window==nil,let session,!session.expired,
              session.owner==choice.owner,account?.device==choice.device,!busy,
              transferring==nil,!reportingPacks.contains(choice.id),!checkingPacks.contains(choice.id) else {return false}
        guard let current=try? DeviceSpace(book,store:files,session:session),
              !current.incomplete,current.extras.contains(choice) else {
            message=String(localized:"Storage changed. Review the files again.")
            return false
        }
        await removePack(choice.id,extrasOnly:true,reviewed:Set(choice.items.map(\.key)))
        guard let pack=book.pack(choice.id),self.session==session,stored,!locked,
              choice.items.allSatisfy({!pack.entries.contains($0)}),
              let vault=packFiles else {return false}
        return choice.items.allSatisfy {item in
            !FileManager.default.fileExists(atPath:vault.original(item).path) &&
            !FileManager.default.fileExists(atPath:vault.partial(item,pack:choice.id).path)
        }
    }
}
