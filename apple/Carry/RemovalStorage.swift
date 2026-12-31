import Foundation
import CryptoKit

// A receipt opens no account. The second, device-only proof can check just
// one fact after service access ends. Neither value can create a session.
struct RemovalTicket:Codable,Identifiable,Equatable {
    let origin,fileKey:String
    let reference,check:String?
    let created:Date
    var receipt:RemovalReceipt?
    var cleared=false
    var id:String {reference ?? check ?? ""}
    var expires:Date {receipt?.expires.asDate ?? created.addingTimeInterval(90*86400)}
    init(_ session:Session,reference:String?=nil) {
        origin=session.origin
        fileKey=session.fileKey
        self.reference=reference
        created=Date()
        func hash(_ value:String)->String {Data(SHA256.hash(data:Data(value.utf8))).urlEncoded}
        check=reference==nil ? hash("carry-device-removal:"+session.owner+":"+hash(session.token)):nil
    }
    var valid:Bool {
        guard origin==Service.defaultOrigin,DeviceStore.validPartition(fileKey) else {return false}
        if let reference {return check==nil && UUID(uuidString:reference) != nil}
        return check?.range(of:#"^[A-Za-z0-9_-]{43}$"#,options:.regularExpression) != nil
    }
}

extension DeviceStore {
    static func validPartition(_ value:String)->Bool {
        value.utf8.count==64 && value.utf8.allSatisfy{(48...57).contains($0) || (97...102).contains($0)}
    }

    // Never derive a path from a user-entered reference. Only the fixed,
    // origin-bound file key may select a workspace. Guest work is separate.
    func clearRemovedWorkspace(_ key:String,drop:ShareDrop?=nil)throws {
        guard Self.validPartition(key) else {throw CarryIssue.storage}
        let manager=FileManager.default
        let root=directory.resolvingSymlinksInPath().standardizedFileURL
        func clear(_ path:URL)throws {
            guard manager.fileExists(atPath:path.path) else {return}
            let target=path.standardizedFileURL
            guard target.resolvingSymlinksInPath().path==target.path else {throw CarryIssue.storage}
            try manager.removeItem(at:target)
        }
        let primary=key+".json",prefix=key+"-window-"
        for name in try manager.contentsOfDirectory(atPath:root.path) {
            if name==primary || name=="support-"+key+".json" || (name.hasPrefix(prefix) && name.hasSuffix(".json") &&
                UUID(uuidString:String(name.dropFirst(prefix.count).dropLast(5))) != nil) {
                try clear(root.appending(path:name))
            } else if name=="open-link.json" || (name.hasPrefix("open-link-window-") && name.hasSuffix(".json") &&
                        UUID(uuidString:String(name.dropFirst("open-link-window-".count).dropLast(5))) != nil) {
                let path=root.appending(path:name)
                guard path.resolvingSymlinksInPath().path==path.path else {throw CarryIssue.storage}
                let window=UUID(uuidString:String(name.dropFirst("open-link-window-".count).dropLast(5)))
                if let route=try atWindow(window).pendingRoute(),
                   Session(owner:route.owner,origin:Service.defaultOrigin,token:"").fileKey==key {try clear(path)}
            }
        }
        if try lastSignIn()?.fileKey==key {try clear(root.appending(path:"last-sign-in.json"))}
        for folder in ["Inbox","Readings","Paper/Inbox"] {
            try clear(root.appending(path:folder).appending(path:key))
        }
        if let drop {
            if (try? drop.current())?.partition==key {try drop.close()}
            try clear(drop.root.resolvingSymlinksInPath().appending(path:key))
        }
    }
}
