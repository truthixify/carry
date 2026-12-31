import Foundation

struct AccountPreferences:Codable,Equatable {
    var displayName,language,zone,weekStarts,dateFormat:String
    var systemLanguage:Bool?
    var clock,transcription,responseLanguage:String?
}
struct AccountDetails:Decodable {
    struct Available:Decodable,Identifiable,Equatable {
        let id,title:String
        let sequence:Int
    }
    struct Usage:Decodable {
        let projects,notes,versions,files,fileBytes,clips,reviews,pending,shared,guest,offers,transfers,connections:Int
    }
    let owner,device,identity:String
    let revision,version:Int
    let profile:AccountPreferences
    let usage:Usage
    let devices:[Device]
    var responseLanguages,transcriptionLanguages:[String]?
    var limits:AccountUsage?
    var available:[Available]?
    var verifiedUntil:Int64?
    var fresh:Bool?

    var requiresSignIn:Bool {(verifiedUntil ?? 0)<=Date().alertMS+5000}
    var current:[Available] {available ?? []}
    func selection(_ spaces:Set<String>)->[Available] {current.filter{spaces.contains($0.id)}}
}
struct AccountRequest:Encodable {
    let action="account"
    let change:AccountAction
}
struct AccountAction:Encodable {
    var kind:String
    var owner:String?
    var version:Int?
    var profile:AccountPreferences?
    var revision:Int?
    var spaces:[String]?
    var history:Bool?
    var audio:Bool?
    var inbox:Bool?
    var copy:String?
    var offset:Int?
    var reference:String?
    var check:String?
    var confirmation:String?
    var removeOwnedProjects:Bool?
}
struct PersonalCopy:Decodable {
    let id,digest:String
    let created,expires:Int64
    let bytes,projects,notes,versions,originals,recordings,tools,pages:Int
    let omissions:[CopyReport.Omission]
    var inventory:PersonalInventory?
    var size:String {ByteCountFormatter.string(fromByteCount:Int64(bytes),countStyle:.file)}
}
struct PersonalPart:Decodable {
    let offset:Int
    let data:Data
    let done:Bool
}
struct PersonalSelection:Equatable {
    var projects=Set<String>()
    var history=false
    var audio=false
    var inbox=false
}
struct PersonalArchive {
    let receipt:PersonalCopy
    let bytes:Data
}
struct PersonalDownload {
    let receipt:PersonalCopy
    private(set) var data=Data()
    init(_ receipt:PersonalCopy)throws {
        guard UUID(uuidString:receipt.id) != nil,receipt.digest.count==64,
              (1...32*1024*1024).contains(receipt.bytes) else {throw CopyError.invalid}
        self.receipt=receipt
    }
    mutating func accept(_ part:PersonalPart)throws {
        guard !part.data.isEmpty,part.data.count<=768*1024,part.offset==data.count+part.data.count,
              part.offset<=receipt.bytes,part.done==(part.offset==receipt.bytes) else {throw CopyError.invalid}
        data.append(part.data)
    }
    func finish()throws->PersonalArchive {
        guard data.count==receipt.bytes,data.sha256==receipt.digest,data.starts(with:[0x50,0x4b,0x03,0x04]) else {
            throw CopyError.invalid
        }
        return PersonalArchive(receipt:receipt,bytes:data)
    }
}

extension Desk {
    func accountDetails(as access:Session?=nil) async throws ->AccountDetails {
        let response=try await accountRequest(AccountAction(kind:"read"),as:access)
        guard let info=response.accountInfo,info.owner==account?.owner,info.identity==account?.identity,
              access != nil || info.device==account?.device else {throw CarryIssue.wrongAccount}
        return info
    }
    func makePersonalCopy(_ selection:PersonalSelection,reviewed:AccountDetails,
                          progress:(Double)->Void={_ in}) async throws ->PersonalArchive {
        guard let original=session,reviewed.owner==original.owner,reviewed.device==account?.device,
              reviewed.available != nil,selection.projects.count==reviewed.selection(selection.projects).count else {
            throw CarryIssue.wrongAccount
        }
        let access=try await reviewed.requiresSignIn ? verifyAccount(original):original
        var copy:String?
        func release(_ copy:String?) async {
            // Cancellation must still discard the server copy and end a fresh
            // verification session. Never interrupt the active notebook.
            await Task {
                if let copy {
                    let discard=AccountRequest(change:AccountAction(kind:"discardCopy",owner:access.owner,copy:copy))
                    _=try? await Service.shared.post(discard,at:access.origin,token:access.token)
                }
                if access != original {
                    _=try? await Service.shared.post(Call(action:"signOut",everywhere:false),at:access.origin,token:access.token)
                }
            }.value
        }
        do {
            let result=try await download()
            await release(copy)
            return result
        } catch {
            await release(copy)
            throw error
        }

        func download() async throws ->PersonalArchive {
            let info=access==original ? reviewed:try await accountDetails(as:access)
            let projects=info.selection(selection.projects)
            guard info.version==reviewed.version,projects==reviewed.selection(selection.projects) else {throw CopyError.changed}
            let action=AccountAction(kind:"personalCopy",owner:info.owner,revision:info.revision,spaces:projects.map(\.id),
                                     history:selection.history,audio:selection.audio,inbox:selection.inbox)
            guard let receipt=try await accountRequest(action,as:access).personalCopy else {throw CopyError.invalid}
            copy=receipt.id
            guard receipt.projects==selection.projects.count,selection.audio || receipt.recordings==0,
                  receipt.inventory?.matches(receipt,selection:selection,order:projects.map(\.id),revision:info.revision) != false else {
                throw CopyError.invalid
            }
            var builder=try PersonalDownload(receipt)
            repeat {
                try Task.checkCancellation()
                guard session==original,!locked else {throw CarryIssue.cancelled}
                let get=AccountAction(kind:"copyBytes",owner:info.owner,copy:receipt.id,offset:builder.data.count)
                guard let part=try await accountRequest(get,as:access).personalPart else {throw CopyError.invalid}
                try builder.accept(part)
                progress(Double(builder.data.count)/Double(receipt.bytes))
            } while builder.data.count<receipt.bytes
            try Task.checkCancellation()
            guard session==original,!locked else {throw CarryIssue.cancelled}
            return try builder.finish()
        }
    }
}
