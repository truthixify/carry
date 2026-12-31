import Foundation

// Keep a local, protected comparison key only. Names and addresses can change
// or match another account and must never decide which notebook to open.
struct PreviousSignIn:Codable {
    let fileKey:String
    init(_ session:Session) {fileKey=session.fileKey}
}

// This stays in memory until the user chooses whether to bring a local note.
// The selected draft must still be the exact snapshot they signed in from.
struct AccountEntrance {
    let session:Session
    let account:Account
    let hint:String?
    let previous:PreviousSignIn?
    let source:Write?
    var different:Bool {previous.map{$0.fileKey != session.fileKey} ?? false}
    var needsChoice:Bool {source != nil || different}
    var label:String {
        guard let hint,!hint.isEmpty else {return account.name}
        return hint
    }

    init(_ reply:Reply,origin:String,label:String,source:Write?,previous:PreviousSignIn?) throws {
        guard let info=reply.data,info.identity==SignInSession.identity,info.version==1,
              let token=reply.token,SignInLink.valid(token),UUID(uuidString:info.owner) != nil,
              let device=info.devices.first(where:{$0.id==info.device}),device.label==label,
              UUID(uuidString:device.id) != nil,["iPhone","iPad"].contains(label) else {
            throw CarryIssue.expired
        }
        guard source==nil || source?.owner=="guest" else {throw CarryIssue.wrongAccount}
        session=Session(owner:info.owner,origin:origin,token:token,expiresAt:reply.sessionExpiresAt)
        guard !session.expired else {throw CarryIssue.expired}
        account=info
        hint=reply.accountHint
        self.source=source
        self.previous=previous
    }

    private func matchesDraft(_ current:Write?,source:Write)->Bool {
        guard var current else {return false}
        // A PencilKit preview can finish rendering while AuthKit is open.
        // Ignore only those newly filled previews. The strokes, stamp, order,
        // page metadata and every other part of the note must still match.
        if let pages=source.pages,current.pages?.count==pages.count {
            for index in pages.indices where pages[index].preview.isEmpty {
                current.pages?[index].preview=Data()
            }
        }
        return current==source
    }

    func opening(_ stored:Notebook,current:Account,guest:Notebook?,copy:Bool) throws ->Notebook {
        guard !session.expired,current.owner==session.owner,current.identity==account.identity,current.device==account.device,
              current.devices.contains(where:{$0.id==current.device}),
              current.version==account.version,stored.account==nil || stored.owner==session.owner else {
            throw CarryIssue.wrongAccount
        }
        var result=stored
        if result.account==nil {result.account=current}
        try result.accept(current)
        if copy {
            guard let source,let guest,guest.account==nil,matchesDraft(guest.local?.write,source:source) else {
                throw CarryIssue.service("draft","This draft changed during sign-in. It stays on this device. Try signing in again to copy it.")
            }
            result.copyLocalNote(from:guest)
            result.selections[result.selected ?? source.note]=guest.selections[source.note]
            if guest.openDocument==source.note {result.openDocument=result.selected}
        }
        return result
    }
}

struct SignInLink {
    static func valid(_ value:String)->Bool {
        value.utf8.count==43 && value.utf8.allSatisfy {
            (65...90).contains($0) || (97...122).contains($0) || (48...57).contains($0) || $0==45 || $0==95
        }
    }
    static func start(origin:String,label:String,challenge:String,state:String) throws ->URL {
        guard ["iPhone","iPad"].contains(label),valid(challenge),valid(state),
              var url=URLComponents(string:try Service.origin(origin)+"/auth/start") else {throw CarryIssue.invalidOrigin}
        url.queryItems=[URLQueryItem(name:"client",value:label),URLQueryItem(name:"challenge",value:challenge),
                        URLQueryItem(name:"appState",value:state)]
        guard let result=url.url else {throw CarryIssue.invalidOrigin}
        return result
    }

    static func ticket(from url:URL,scheme:String,state:String) throws ->String {
        guard valid(state),!scheme.isEmpty,url.scheme==scheme,url.host=="signin",url.user==nil,url.password==nil,url.port==nil,
              url.path.isEmpty,url.fragment==nil,
              let items=URLComponents(url:url,resolvingAgainstBaseURL:false)?.queryItems,
              items.count==2,items.filter({$0.name=="state"}).count==1,
              items.first(where:{$0.name=="state"})?.value==state else {throw CarryIssue.expired}
        if let reason=items.first(where:{$0.name=="error"})?.value {
            switch reason {
            case "cancelled":throw CarryIssue.cancelled
            case "verify":throw CarryIssue.service("verify","Verify your email, then tap Sign in again.")
            case "unavailable":throw CarryIssue.service("configuration","Carry sign-in is unavailable. Try again later.")
            default:throw CarryIssue.expired
            }
        }
        guard let ticket=items.first(where:{$0.name=="ticket"})?.value,
              valid(ticket) else {throw CarryIssue.expired}
        return ticket
    }
}
