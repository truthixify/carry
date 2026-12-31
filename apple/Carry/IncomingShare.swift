import Foundation

// This file is also compiled into Carry's share extension. It contains no sign-in,
// project metadata, Keychain operations or network client.
struct IncomingShare:Codable,Equatable {
    enum Kind:String,Codable {case file, text, link}
    enum Problem:LocalizedError {
        case unavailable, invalid, tooLarge, full
        var errorDescription:String? {
            switch self {
            case .unavailable: return "Open Carry and unlock the intended workspace, then share again."
            case .invalid: return "Choose one text selection, web link, photo, PDF, audio clip or supported document."
            case .tooLarge: return "Choose a file up to 8 MB or up to 100,000 characters of text."
            case .full: return "Open Carry to review your previous shares before saving more."
            }
        }
    }
    static let maximum=8*1024*1024
    static let extensions=["txt","md","markdown","csv","pdf","png","jpeg","jpg","webp","wav","m4a","mp3","ogg","aac","flac"]
    let id:UUID
    let kind:Kind
    let name:String
    let data:Data
    let received:Date

    init(kind:Kind,name:String,data:Data,now:Date=Date()) throws {
        self.id=UUID();self.kind=kind;self.name=name;self.data=data;received=now
        try validate()
    }
    static func words(_ input:String,linkOnly:Bool=false) throws ->Self {
        let value=input.trimmingCharacters(in:.whitespacesAndNewlines)
        guard !value.isEmpty else {throw Problem.invalid}
        guard input.utf16.count<=100_000 else {throw Problem.tooLarge}
        let link=isLink(value)
        if linkOnly && !link {throw Problem.invalid}
        return try Self(kind:link ? .link:.text,name:link ? "Shared link.txt":"Shared text.txt",
                        data:Data((link ? value:input).utf8))
    }
    static func isLink(_ value:String)->Bool {
        guard value.utf16.count<=2048,value.rangeOfCharacter(from:.whitespacesAndNewlines)==nil,
              let link=URLComponents(string:value),let scheme=link.scheme?.lowercased(),
              ["http","https"].contains(scheme),link.host?.isEmpty==false,
              link.user==nil,link.password==nil else {return false}
        return true
    }
    func validate() throws {
        guard data.count<=Self.maximum else {throw Problem.tooLarge}
        guard !data.isEmpty,!name.isEmpty,name.utf16.count<=180,
              name.rangeOfCharacter(from:.controlCharacters)==nil,
              !name.contains("/"),!name.contains("\\"),!name.contains(":"),
              Self.extensions.contains((name as NSString).pathExtension.lowercased()) else {throw Problem.invalid}
        if kind != .file {
            guard let value=String(data:data,encoding:.utf8),value.utf16.count<=100_000,
                  !value.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty,
                  kind != .link || Self.isLink(value) else {throw Problem.invalid}
        }
    }
}

// Only the random grant and an opaque owner partition are shared. The grant is
// checked again on save so a sheet opened before sign-out cannot switch owners.
struct ShareDrop {
    struct Grant:Codable,Equatable {
        let partition:String
        let permit:UUID
        let until:Date
    }
    let root:URL
    private var marker:URL {root.appending(path:"Current")}
    static var configured:ShareDrop? {
        guard let group=Bundle.main.object(forInfoDictionaryKey:"CarryShareGroup") as? String,group.hasPrefix("group."),
              let folder=FileManager.default.containerURL(forSecurityApplicationGroupIdentifier:group) else {return nil}
        return ShareDrop(root:folder.appending(path:"Pending shares"))
    }
    private func folder(_ partition:String) throws ->URL {
        guard partition=="guest" || (partition.count==64 && partition.allSatisfy(\.isHexDigit)) else {
            throw IncomingShare.Problem.unavailable
        }
        return root.appending(path:partition)
    }
    private func prepare(_ directory:URL) throws {
        try FileManager.default.createDirectory(at:directory,withIntermediateDirectories:true,
            attributes:[.protectionKey:FileProtectionType.complete])
        var location=root
        var values=URLResourceValues()
        values.isExcludedFromBackup=true
        try location.setResourceValues(values)
    }
    func current(now:Date=Date()) throws ->Grant {
        guard let bytes=try? Data(contentsOf:marker),
              let grant=try? PropertyListDecoder().decode(Grant.self,from:bytes),
              grant.until>now else {throw IncomingShare.Problem.unavailable}
        _=try folder(grant.partition)
        return grant
    }
    @discardableResult
    func open(_ partition:String,now:Date=Date()) throws ->Grant {
        try prepare(folder(partition))
        let previous=try? current(now:now)
        let permit=previous.flatMap {$0.partition==partition ? $0.permit:nil} ?? UUID()
        let grant=Grant(partition:partition,permit:permit,until:now.addingTimeInterval(86400))
        try PropertyListEncoder().encode(grant).write(to:marker,options:[.atomic,.completeFileProtection])
        return grant
    }
    func close() throws {
        if FileManager.default.fileExists(atPath:marker.path) {try FileManager.default.removeItem(at:marker)}
    }
    private func check(_ grant:Grant,now:Date) throws {
        let active=try current(now:now)
        guard active.partition==grant.partition,active.permit==grant.permit,grant.until>now else {
            throw IncomingShare.Problem.unavailable
        }
    }
    func save(_ item:IncomingShare,with grant:Grant,now:Date=Date()) throws {
        try item.validate()
        try check(grant,now:now)
        let directory=try folder(grant.partition)
        let target=directory.appending(path:item.id.uuidString+".pending")
        if FileManager.default.fileExists(atPath:target.path) {
            guard try read(target)==item else {throw IncomingShare.Problem.invalid}
            return
        }
        guard try contents(directory).count<20 else {throw IncomingShare.Problem.full}
        let encoder=PropertyListEncoder()
        encoder.outputFormat = .binary
        let bytes=try encoder.encode(item)
        try check(grant,now:now)
        try bytes.write(to:target,options:[.atomic,.completeFileProtection])
    }
    private func contents(_ directory:URL) throws ->[URL] {
        try FileManager.default.contentsOfDirectory(at:directory,includingPropertiesForKeys:nil)
            .filter { $0.pathExtension=="pending" }
    }
    private func read(_ file:URL) throws ->IncomingShare {
        let info=try file.resourceValues(forKeys:[.isRegularFileKey,.isSymbolicLinkKey,.fileSizeKey])
        guard info.isRegularFile==true,info.isSymbolicLink != true,
              let size=info.fileSize,size<=IncomingShare.maximum+8192 else {throw IncomingShare.Problem.invalid}
        let item=try PropertyListDecoder().decode(IncomingShare.self,from:Data(contentsOf:file))
        guard file.lastPathComponent==item.id.uuidString+".pending" else {throw IncomingShare.Problem.invalid}
        try item.validate()
        return item
    }
    // The destination commits by ID before acknowledgement. A crash at this
    // boundary can replay the same file, never a new capture or a new operation.
    func collect(_ grant:Grant,now:Date=Date(),accept:(IncomingShare)throws->Void) throws ->Int {
        try check(grant,now:now)
        var count=0,problem:Error?
        for file in try contents(folder(grant.partition)) {
            do {
                try check(grant,now:now)
                try accept(read(file))
                try FileManager.default.removeItem(at:file)
                count+=1
            } catch {problem=error}
        }
        if let problem {throw problem}
        return count
    }
}
