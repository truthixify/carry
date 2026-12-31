import Foundation

struct ServiceStatus:Decodable {
    enum State:String,Decodable {case reachable,limited,paused,maintenance}
    let state:State
    let at:Int64
    let paused:[String]

    static func check() async throws ->Self {
        let reply=try await Service.shared.post(Call(action:"serviceStatus"),at:Service.defaultOrigin)
        guard let value=reply.serviceStatus,value.at>0,Set(value.paused).count==value.paused.count else {
            throw CarryIssue.unconfirmed
        }
        return value
    }
}

enum HelpTopic:String,Codable,CaseIterable,Identifiable {
    case problem="Problem with Carry"
    case access="Access"
    case installation="Installation"
    case accessibility="Accessibility"
    case removal="Account removal"
    var id:String {rawValue}
}

struct SupportMessage:Encodable,Equatable {
    let topic:HelpTopic
    let body:String
    init?(topic:HelpTopic,text:String,diagnostics:String?=nil) {
        let clean=text.trimmingCharacters(in:.whitespacesAndNewlines)
        guard clean.utf16.count>=8 else {return nil}
        self.topic=topic
        body=clean+(diagnostics.map{"\n\n"+$0} ?? "")
        guard body.utf16.count<=2000 else {return nil}
    }
}

struct SupportRequest:Encodable {
    let action="support"
    let reference:String
    let message:SupportMessage?
}

struct SupportResponse:Decodable {
    let at,until:Int64
    let response:String?
}

struct HelpReference:Codable,Equatable,Identifiable {
    let id:String
    let until:Date
    let confirmed:Bool
    static func valid(_ raw:String)->Bool {
        raw.utf8.count==36 && raw.range(of:#"^[0-9a-f]{8}-[0-9a-f]{4}-4[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$"#,options:.regularExpression) != nil
    }
    init(id:String=newID(),now:Date=Date(),receipt:SupportResponse?=nil) {
        self.id=id
        until=receipt?.until.asDate ?? now.addingTimeInterval(30*86400)
        confirmed=receipt != nil
    }
}

// Store only the lookup capability and its expiry. Never save the report
// text or reply. A locked app cannot read any account's support references.
enum HelpScope:Equatable {
    case workspace(String),local,locked
    fileprivate var key:String? {
        switch self {
        case .workspace(let key):return DeviceStore.validPartition(key) ? key:nil
        case .local:return "local"
        case .locked:return nil
        }
    }
}

extension DeviceStore {
    private func supportFile(_ scope:HelpScope)throws ->URL {
        guard let key=scope.key else {throw CarryIssue.storage}
        let path=directory.resolvingSymlinksInPath().appending(path:"support-"+key+".json")
        if (try? path.resourceValues(forKeys:[.isSymbolicLinkKey]).isSymbolicLink)==true {throw CarryIssue.storage}
        return path
    }
    func references(_ scope:HelpScope,now:Date=Date())throws ->[HelpReference] {
        if scope == .locked {return []}
        let path=try supportFile(scope)
        do {
            let all=try JSONDecoder().decode([HelpReference].self,from:Data(contentsOf:path))
            guard all.count<=20,Set(all.map(\.id)).count==all.count,all.allSatisfy({HelpReference.valid($0.id)}) else {
                throw CarryIssue.storage
            }
            return all.filter{$0.until>now}
        } catch let error as CocoaError where error.code == .fileReadNoSuchFile {return []}
        catch {throw CarryIssue.storage}
    }
    @MainActor func rememberHelp(_ value:HelpReference,scope:HelpScope,forget:Bool=false,now:Date=Date())throws {
        guard HelpReference.valid(value.id) else {throw CarryIssue.storage}
        let path=try supportFile(scope)
        var list=try references(scope,now:now)
        list.removeAll{$0.id==value.id}
        if !forget,value.until>now {
            guard list.count<20 else {throw HelpIssue.full}
            list.insert(value,at:0)
        }
        if list.isEmpty {
            if FileManager.default.fileExists(atPath:path.path) {try FileManager.default.removeItem(at:path)}
        } else {try writeProtected(list,to:path)}
    }
}

enum HelpIssue:Error,LocalizedError {
    case full,keepReference
    var errorDescription:String? {
        switch self {
        case .full:return "Save and remove an older reference on this device before sending another request."
        case .keepReference:return "Keep a copy of your private reference first."
        }
    }
}

extension Desk {
    var helpScope:HelpScope {
        guard !locked else {return .locked}
        if let session {
            guard session.origin==Service.defaultOrigin,account?.owner==session.owner else {return .locked}
            return .workspace(session.fileKey)
        }
        return account==nil ? .local:.locked
    }

    // Only fixed categories and numeric counts. Never interpolate an error,
    // account field, file name, receipt identifier or text from the notebook.
    func supportDetails()->String {
        let build=Int(Bundle.main.object(forInfoDictionaryKey:"CFBundleVersion") as? String ?? "") ?? 0
        let os=ProcessInfo.processInfo.operatingSystemVersion.majorVersion
        let system=label=="iPad" ? "iPadOS":"iOS"
        var fields=["Carry build \(build)","\(system) \(os)"]
        if helpScope != .locked {
            fields.append(stored ? "Device save confirmed":"Device save unconfirmed")
            if let summary=syncHelp {
                fields.append(contentsOf:summary.diagnostics)
                fields.append(offline ? "Last connection unavailable":"No connection error recorded")
            }
        }
        return fields.joined(separator:"\n")
    }

    func requestHelp(_ record:HelpReference,scope:HelpScope,message:SupportMessage?=nil,
                     keptReference:Bool=false) async throws ->SupportResponse {
        guard helpScope==scope,HelpReference.valid(record.id) else {throw CarryIssue.wrongAccount}
        if message != nil {
            guard !record.confirmed,record.until>Date() else {throw CarryIssue.unconfirmed}
            if scope == .locked {
                guard keptReference else {throw HelpIssue.keepReference}
            } else {
                // A lost acknowledgement must still leave a way to check
                // the first request without sending a second message.
                try files.rememberHelp(record,scope:scope)
            }
        }
        let request=SupportRequest(reference:record.id,message:message)
        let result=try await Service.shared.post(request,at:Service.defaultOrigin)
        guard helpScope==scope else {throw CarryIssue.wrongAccount}
        guard let reply=result.support,reply.at>0,reply.until>reply.at,reply.until-reply.at<=30*86_400_000,
              (reply.response?.utf16.count ?? 0)<=2000 else {throw CarryIssue.unconfirmed}
        if scope != .locked,try files.references(scope).contains(where:{$0.id==record.id}) {
            try files.rememberHelp(HelpReference(id:record.id,receipt:reply),scope:scope)
        }
        return reply
    }
}
