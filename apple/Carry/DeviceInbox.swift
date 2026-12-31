import Foundation
import AVFAudio
import CryptoKit

// Originals stay out of the notebook JSON so typing a character never rewrites a recording.
struct DeviceInbox {
    struct Item:Codable,Identifiable,Equatable {
        let id:String
        let name,origin,sha256:String
        let capturedAt:Int64
        let bytes:Int
        var sharedKind:IncomingShare.Kind?
        var needsReview:Bool?
        var size:String {ByteCountFormatter.string(fromByteCount:Int64(bytes),countStyle:.file)}
        var ext:String {(name as NSString).pathExtension.lowercased()}
    }
    let folder:URL
    let owner:String?
    init(session:Session?,root:URL=DeviceStore().directory,voice:Bool=false,lectures:Bool=false,assistant:Bool=false,window:UUID?=nil) {
        let home=root.appending(path:"Inbox").appending(path:session?.fileKey ?? "guest")
        let temporary=home.appending(path:"Requests")
        folder=assistant ? (window.map{temporary.appending(path:$0.uuidString)} ?? temporary):voice ? home.appending(path:"Voice"):lectures ? home.appending(path:"Lectures"):home
        owner=session?.owner
    }
    // Only the active window's ephemeral requests are disposable. Voice
    // answers, imported audio and lecture clips have independent lifetimes.
    static func clearRequests(for session:Session,files:DeviceStore)throws {
        let requests=DeviceInbox(session:session,root:files.directory,assistant:true,window:files.window)
        let fm=FileManager.default
        guard fm.fileExists(atPath:requests.folder.path) else {return}
        for file in try requests.recordings() where requests.owns(file) {
            guard (try file.resourceValues(forKeys:[.isRegularFileKey,.isSymbolicLinkKey])).isRegularFile==true,
                  (try file.resourceValues(forKeys:[.isSymbolicLinkKey])).isSymbolicLink != true else {continue}
            try fm.removeItem(at:file)
        }
    }
    func prepare() throws {
        try FileManager.default.createDirectory(at:folder,withIntermediateDirectories:true,
            attributes:[.protectionKey:FileProtectionType.complete])
        var settings=URLResourceValues()
        settings.isExcludedFromBackup=true
        var url=folder
        try url.setResourceValues(settings)
    }
    private func file(_ id:String,_ ext:String) throws ->URL {
        guard UUID(uuidString:id) != nil else {throw CarryIssue.storage}
        return folder.appending(path:id+"."+ext)
    }
    private func size(_ url:URL)throws->Int {
        let details=try url.resourceValues(forKeys:[.isRegularFileKey,.isSymbolicLinkKey,.fileSizeKey])
        guard details.isRegularFile==true,details.isSymbolicLink != true,let bytes=details.fileSize
        else {throw CarryIssue.storage}
        return bytes
    }
    // A write interrupted between the bytes and the receipt must not hide
    // other originals. Keep unreadable files intact for a later retry.
    func inventory() throws ->(items:[Item],unavailable:Int) {
        try prepare()
        let files=try FileManager.default.contentsOfDirectory(at:folder,includingPropertiesForKeys:nil)
        let ids=Set(files.filter{["json","data"].contains($0.pathExtension)}.map{$0.deletingPathExtension().lastPathComponent})
        var items=[Item]()
        for id in ids {
            do {
                let record=try file(id,"json")
                guard try size(record)<=16*1024 else {continue}
                let item=try JSONDecoder().decode(Item.self,from:Data(contentsOf:record))
                guard item.id==id,!item.name.isEmpty,item.name.utf16.count<=180,
                      PickedSource.extensions.contains(item.ext),
                      ["picked","microphone","camera","shared"].contains(item.origin),
                      (1...PickedSource.limit).contains(item.bytes),
                      try size(file(id,"data"))==item.bytes else {continue}
                items.append(item)
            } catch {continue}
        }
        return (items.sorted{$0.capturedAt>$1.capturedAt},ids.count-items.count)
    }
    func drafts() throws ->[Item] {try inventory().items}
    func read(_ item:Item) throws ->Data {
        let url=try file(item.id,"data")
        guard (1...PickedSource.limit).contains(item.bytes),try size(url)==item.bytes else {throw PickedSource.Problem.unreadable}
        let bytes=try Data(contentsOf:url)
        guard bytes.count==item.bytes,bytes.sha256==item.sha256 else {throw PickedSource.Problem.unreadable}
        return bytes
    }
    func keepShare(_ source:IncomingShare,review:Bool=false) throws ->Item {
        try source.validate()
        return try keep(PickedSource(id:source.id.uuidString.lowercased(),name:source.name,bytes:source.data),
                        origin:"shared",at:source.received,kind:source.kind,review:review)
    }
    func keep(_ input:PickedSource,origin:String,at:Date=Date(),kind:IncomingShare.Kind?=nil,review:Bool=false) throws -> Item {
        guard !input.bytes.isEmpty,input.bytes.count<=PickedSource.limit else {throw PickedSource.Problem.size}
        guard !input.name.isEmpty,input.name.utf16.count<=180,
              PickedSource.extensions.contains((input.name as NSString).pathExtension.lowercased()),
              ["picked","microphone","camera","shared"].contains(origin) else {throw PickedSource.Problem.type}
        try prepare()
        let item=Item(id:input.id,name:input.name,origin:origin,sha256:input.bytes.sha256,
                      capturedAt:Int64(at.timeIntervalSince1970*1000),bytes:input.bytes.count,sharedKind:kind,needsReview:review ? true:nil)
        let blob=try file(item.id,"data"),record=try file(item.id,"json")
        if FileManager.default.fileExists(atPath:record.path) {
            let old=try JSONDecoder().decode(Item.self,from:Data(contentsOf:record))
            guard old.sha256==item.sha256,old.id==item.id,old.name==item.name,old.sharedKind==item.sharedKind else {throw CarryIssue.storage}
            _=try read(old)
            return old
        }
        try input.bytes.write(to:blob,options:[.atomic,.completeFileProtection])
        try JSONEncoder().encode(item).write(to:record,options:[.atomic,.completeFileProtection])
        return item
    }
    func reviewed(_ item:Item) throws {
        let record=try file(item.id,"json")
        guard item.needsReview==true,FileManager.default.fileExists(atPath:record.path) else {return}
        var current=try JSONDecoder().decode(Item.self,from:Data(contentsOf:record))
        guard current==item else {return}
        current.needsReview=nil
        try JSONEncoder().encode(current).write(to:record,options:[.atomic,.completeFileProtection])
    }
    func discard(_ item:Item) throws {
        let record=try file(item.id,"json")
        let old=try JSONDecoder().decode(Item.self,from:Data(contentsOf:record))
        guard old==item else {throw CarryIssue.storage}
        let data=try file(item.id,"data")
        if FileManager.default.fileExists(atPath:data.path) {try FileManager.default.removeItem(at:data)}
        try FileManager.default.removeItem(at:record)
    }
    func queued(_ item:Item,account:Account,space:String?,text:String="",task:String?=nil) throws ->QueuedClip {
        guard owner==account.owner,space==nil || account.spaces.contains(where:{$0.id==space}) else {throw CarryIssue.wrongAccount}
        let bytes=try read(item)
        if let task, !account.spaces.contains(where:{$0.id==space && $0.details.tasks.contains(where:{$0.id==task})}) {
            throw CarryIssue.wrongAccount
        }
        let body:CaptureBody
        var title=item.name
        switch item.sharedKind {
        case .text:
            let words=String(decoding:bytes,as:UTF8.self)
            body=CaptureBody(kind:"text",text:text.isEmpty ? words:words+"\n"+text)
            title=String(words.trimmingCharacters(in:.whitespacesAndNewlines).prefix(90))
        case .link:
            let url=String(decoding:bytes,as:UTF8.self)
            body=CaptureBody(kind:"link",text:text,url:url)
            title=URLComponents(string:url)?.host ?? "Shared link"
        case .file,nil:
            body=CaptureBody(kind:"file",text:text,original:.init(name:item.name,bytes:item.bytes,data:bytes,sha256:item.sha256))
        }
        guard body.supported else {throw PickedSource.Problem.size}
        var result=QueuedClip(account:account,title:title,origin:item.origin,body:body,space:space,task:task)
        // If the process ends after queue persistence, the original and its retry refer to one capture.
        result.call.clip=item.id
        result.call.operation=item.id
        result.call.command?.capturedAt=item.capturedAt
        return result
    }
    var available:Int64? {
        (try? folder.resourceValues(forKeys:[.volumeAvailableCapacityForImportantUsageKey]))?.volumeAvailableCapacityForImportantUsage
    }
}

extension Desk {
    var inboxFiles:DeviceInbox {DeviceInbox(session:session,root:files.directory)}
}
