import Foundation
import Security
import CryptoKit

struct Session: Codable, Equatable {
    let owner, origin, token: String
    // Older Keychain items have no date. The service still checks them on
    // every request, including the first refresh after a relaunch.
    var expiresAt:Int64?
    var expired:Bool {expiresAt.map{$0.asDate<=Date()} ?? false}
    var fileKey: String {
        SHA256.hash(data:Data((origin+"\n"+owner).utf8)).map {String(format:"%02x",$0)}.joined()
    }
}

struct DeviceStore {
    let directory: URL
    let window:UUID?
    static var home:URL {
        let directory=URL.applicationSupportDirectory.appending(path:"Carry")
        #if CARRY_RECOVERY
        return RecoveryRun.directory(in:directory)
        #else
        return directory
        #endif
    }

    init(directory: URL = DeviceStore.home,window:UUID?=nil) {
        self.directory = directory
        self.window=window
    }

    private var suffix:String { window.map{"-window-"+$0.uuidString} ?? "" }
    func atWindow(_ key:UUID?)->DeviceStore {DeviceStore(directory:directory,window:key)}

    func otherWindows(_ session:Session?) throws -> [WindowSlot] {
        let key=session?.fileKey ?? "local"
        let prefix=key+"-window-"
        let files=try FileManager.default.contentsOfDirectory(atPath:directory.path)
        return files.compactMap { name -> WindowSlot? in
            if name==key+".json",window != nil {return WindowSlot(id:nil)}
            guard name.hasPrefix(prefix),name.hasSuffix(".json"),
                  let id=UUID(uuidString:String(name.dropFirst(prefix.count).dropLast(5))),id != window else {return nil}
            return WindowSlot(id:id)
        }.sorted {$0.label<$1.label}
    }

    private func file(_ session: Session?) -> URL {
        directory.appendingPathComponent((session?.fileKey ?? "local") + suffix + ".json")
    }

    func notebookLocation(_ session:Session?)->URL {file(session)}

    func read(_ session: Session?) throws -> Notebook {
        do {
            let data = try Data(contentsOf:file(session))
            let value = try JSONDecoder().decode(Notebook.self,from:data)
            guard value.version == 1, value.account?.owner == session?.owner,
                  value.validDrafts else { throw CarryIssue.wrongAccount }
            return value
        } catch let error as CocoaError where error.code == .fileReadNoSuchFile {
            return Notebook()
        } catch { throw CarryIssue.storage }
    }

    // Entry and privacy decisions must survive termination immediately after a tap.
    // Only the Keychain holds the credential. The marker alone never opens an account.
    enum Entry: String, Codable { case local, account, locked }
    private var entryFile: URL { directory.appendingPathComponent("entry.json") }

    func entry() throws -> Entry? {
        do { return try JSONDecoder().decode(Entry.self,from:Data(contentsOf:entryFile)) }
        catch let error as CocoaError where error.code == .fileReadNoSuchFile { return nil }
        catch { throw CarryIssue.storage }
    }

    // Older installations recorded their privacy decision in preferences.
    // Nothing may open until the protected marker is on disk. A failed
    // migration leaves that decision available for the next launch.
    func openingEntry(vault:any SessionVault,legacy:UserDefaults = .standard)throws ->Entry {
        if let saved=try entry() {return saved}
        let value:Entry
        if !legacy.bool(forKey:"CarryInstalled") {
            // A new installation must never inherit an old Keychain entry.
            try vault.replace(with:nil)
            value = .local
        } else if legacy.bool(forKey:"CarryPrivacy") {
            value = .locked
        } else {
            value = try vault.session()==nil ? .local:.account
        }
        try remember(value)
        return value
    }
    func remember(_ entry:Entry) throws {
        try writeProtected(entry,to:entryFile)
    }

    func write(_ value: Notebook, session: Session?) throws {
        guard value.account?.owner == session?.owner, value.validDrafts else { throw CarryIssue.wrongAccount }
        try writeProtected(value,to:file(session))
    }

    private var lastSignInFile:URL {directory.appendingPathComponent("last-sign-in.json")}
    func lastSignIn() throws ->PreviousSignIn? {
        do {return try JSONDecoder().decode(PreviousSignIn.self,from:Data(contentsOf:lastSignInFile))}
        catch let error as CocoaError where error.code == .fileReadNoSuchFile {return nil}
        catch {throw CarryIssue.storage}
    }
    func rememberSignIn(_ choice:PreviousSignIn) throws {
        try writeProtected(choice,to:lastSignInFile)
    }

    private struct RouteRecord:Codable { let route:CarryRoute? }
    private var routeFile:URL {directory.appendingPathComponent("open-link"+suffix+".json")}
    func pendingRoute() throws -> CarryRoute? {
        do {return try JSONDecoder().decode(RouteRecord.self,from:Data(contentsOf:routeFile)).route}
        catch let error as CocoaError where error.code == .fileReadNoSuchFile {return nil}
    }
    func pendingRoute(_ route:CarryRoute?) throws {
        try writeProtected(RouteRecord(route:route),to:routeFile)
    }

    private var removalFile:URL {directory.appending(path:"removal-requests.json")}
    func removals() throws ->[RemovalTicket] {
        do {return try JSONDecoder().decode([RemovalTicket].self,from:Data(contentsOf:removalFile))}
        catch let error as CocoaError where error.code == .fileReadNoSuchFile {return []}
        catch {throw CarryIssue.storage}
    }
    // Different windows share the same record. Re-read it inside one main
    // actor turn so a delayed status check cannot overwrite another request.
    @MainActor func record(_ ticket:RemovalTicket,forget:Bool=false)throws {
        guard ticket.valid else {throw CarryIssue.wrongAccount}
        var list=try removals()
        if let index=list.firstIndex(where:{$0.id==ticket.id}) {
            let before=list[index]
            guard before.origin==ticket.origin,before.fileKey==ticket.fileKey else {throw CarryIssue.wrongAccount}
            if forget {list.remove(at:index)}
            else {
                var next=ticket
                if next.receipt==nil {next.receipt=before.receipt}
                if before.cleared {next.cleared=true}
                list[index]=next
            }
        } else if !forget {list.append(ticket)}
        if list.isEmpty {
            if FileManager.default.fileExists(atPath:removalFile.path) {try FileManager.default.removeItem(at:removalFile)}
        } else {try writeProtected(list,to:removalFile)}
    }

    func writeProtected<T:Encodable>(_ value:T,to target:URL) throws {
        try FileManager.default.createDirectory(at:directory,withIntermediateDirectories:true)
        var path = directory
        var settings = URLResourceValues()
        settings.isExcludedFromBackup = true
        try path.setResourceValues(settings)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.withoutEscapingSlashes]
        let bytes = try encoder.encode(value)
        try bytes.write(to:target,options:[.atomic,.completeFileProtection])
    }
}

protocol SessionVault {
    func session() throws -> Session?
    func replace(with session:Session?) throws
}

struct Keychain:SessionVault {
    private var service:String {
        let id=Bundle.main.bundleIdentifier!
        #if CARRY_RECOVERY
        return RecoveryRun.service(id)
        #else
        return id
        #endif
    }

    private var query: [String:Any] {
        [kSecClass as String:kSecClassGenericPassword,
         kSecAttrService as String:service,
         kSecAttrAccount as String:"carry-session-v1"]
    }

    func session() throws -> Session? {
        var lookup = query
        lookup[kSecReturnData as String] = true
        var value: CFTypeRef?
        let status = SecItemCopyMatching(lookup as CFDictionary, &value)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess, let data = value as? Data else { throw CarryIssue.storage }
        return try JSONDecoder().decode(Session.self,from:data)
    }

    func replace(with session: Session?) throws {
        guard let session else {
            let status = SecItemDelete(query as CFDictionary)
            guard status == errSecSuccess || status == errSecItemNotFound else { throw CarryIssue.storage }
            return
        }
        let fields: [String:Any] = [
            kSecValueData as String:try JSONEncoder().encode(session),
            kSecAttrAccessible as String:kSecAttrAccessibleWhenUnlockedThisDeviceOnly
        ]
        let status = SecItemUpdate(query as CFDictionary, fields as CFDictionary)
        if status == errSecItemNotFound {
            let result = SecItemAdd(query.merging(fields) { _, new in new } as CFDictionary,nil)
            guard result == errSecSuccess else { throw CarryIssue.storage }
        } else if status != errSecSuccess { throw CarryIssue.storage }
    }
}
