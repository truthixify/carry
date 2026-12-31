import Foundation

actor ShareReceiver {
    static let shared=ShareReceiver()

    func process(_ drop:ShareDrop,grant:ShareDrop.Grant,into inbox:DeviceInbox,known:Set<String>) throws ->[DeviceInbox.Item] {
        guard inbox.folder.lastPathComponent==grant.partition else {throw CarryIssue.wrongAccount}
        var added=[DeviceInbox.Item]()
        _=try drop.collect(grant) { incoming in
            guard !known.contains(incoming.id.uuidString.lowercased()) else {return}
            added.append(try inbox.keepShare(incoming,review:true))
        }
        if added.isEmpty {
            return try inbox.drafts().filter{$0.needsReview==true && !known.contains($0.id)}
        }
        return added
    }

    func copy(_ file:URL,into inbox:DeviceInbox) throws ->DeviceInbox.Item {
        guard file.isFileURL else {throw IncomingShare.Problem.invalid}
        let granted=file.startAccessingSecurityScopedResource()
        defer {if granted {file.stopAccessingSecurityScopedResource()}}
        // Files may pass a scoped URL or deliver a copy inside Documents/Inbox.
        let incoming=URL.documentsDirectory.appending(path:"Inbox").resolvingSymlinksInPath().standardizedFileURL
        let resolved=file.resolvingSymlinksInPath().standardizedFileURL
        let local=resolved.deletingLastPathComponent().path==incoming.path
        guard granted || local else {throw IncomingShare.Problem.unavailable}
        let source=try PickedSource.read(file)
        let value=try IncomingShare(kind:.file,name:source.name,data:source.bytes)
        let item=try inbox.keepShare(value,review:true)
        if local {try? FileManager.default.removeItem(at:resolved)}
        return item
    }
}

extension Desk {
    func openDocumentCopy(_ url:URL) {
        guard !locked,stored else {message="Unlock Carry, then open this file again from Files.";return}
        let target=inboxFiles
        Task {
            do {
                let saved=try await ShareReceiver.shared.copy(url,into:target)
                if !locked,target.folder==inboxFiles.folder {presentIncoming([saved])}
            } catch {
                guard target.folder==inboxFiles.folder,!locked else {return}
                message="Couldn’t copy the file. In Capture, choose Open a file and select a downloaded item up to 8 MB."
            }
        }
    }

    func receivePendingShares() async {
        guard let drop=ShareDrop.configured,!locked,stored else {return}
        let target=inboxFiles
        let known=Set(book.clips.map(\.id)+(account?.library?.captures ?? []).map(\.id))
        do {
            let grant=try drop.open(session?.fileKey ?? "guest")
            let added=try await ShareReceiver.shared.process(drop,grant:grant,into:target,known:known)
            guard !locked,inboxFiles.folder==target.folder else {return}
            presentIncoming(added)
        } catch {
            if !locked,target.folder==inboxFiles.folder {
                message="Some shared items are still waiting. Check storage, unlock Carry and reopen to retry."
            }
        }
    }

    private func presentIncoming(_ items:[DeviceInbox.Item]) {
        guard !items.isEmpty else {return}
        message=items.count==1 ? "Shared item saved on this device. Review in Capture.":"Shared items saved on this device. Review in Capture."
        guard !busy,stored,panel==nil || panel == .intake else {return}
        receivedShare=items.count==1 ? items.first:nil
        panel = .intake
    }
}
