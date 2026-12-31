import Foundation

// Owner-only, transient preview. No link, visitor contact details or
// question text is added to the delivery command or saved to the notebook.
struct OfficeDelivery:Identifiable,Equatable {
    struct Target:Identifiable,Equatable {
        let id,member,label,question:String
        let version:Int
        let expires:Int64
    }
    let owner,device,room,space,title,group,state,answer:String
    let edition,version,revision:Int
    let targets:[Target]
    let source:OfficeFact?
    let expires:Int64
    let delivered:Int
    var id:String {group+"-"+String(revision)}
    var kind:String {state=="draft" ? "approve":"send"}
    var people:Int {Set(targets.map(\.member)).count}
    var recipients:Set<String> {Set(targets.map(\.id))}

    init?(_ room:OfficeRoom,group:String,selected:Set<String>,account:Account,now:Date) {
        guard room.state=="active",room.expires>now.alertMS,account.spaces.contains(where:{$0.id==room.space}),
              let board=room.board,board.valid,board.edition==room.edition,board.expires==room.expires,
              let groupInfo=room.groups?.first(where:{$0.id==group}),
              ["draft","approved","partial"].contains(groupInfo.state),
              groupInfo.state=="draft" || groupInfo.approved != nil,
              let answer=groupInfo.answer,answer.utf16.count<=1600,!answer.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty,
              !selected.isEmpty,selected==Set(groupInfo.waiting.map(\.id)),selected.count==groupInfo.waiting.count,
              groupInfo.questions.count==Set(groupInfo.questions.map(\.id)).count else {return nil}
        var rows=[Target]()
        for question in groupInfo.waiting {
            guard let member=room.member(question),!member.blocked,question.group==group,question.expires>now.alertMS,
                  question.sent==nil,question.reply==nil else {return nil}
            rows.append(Target(id:question.id,member:member.id,label:member.label,question:question.question,
                               version:member.version,expires:question.expires))
        }
        let fact=board.facts.first{$0.id==groupInfo.source}
        guard groupInfo.source==nil || fact != nil else {return nil}
        owner=account.owner;device=account.device
        self.room=room.id;space=room.space;title=board.title;edition=room.edition;version=room.version
        self.group=group;revision=groupInfo.revision;state=groupInfo.state
        self.answer=answer;source=fact;expires=room.expires
        targets=rows.sorted{($0.label,$0.id)<($1.label,$1.id)}
        delivered=groupInfo.questions.filter{$0.state=="answered" && $0.sent != nil}.count
    }

    func command(in latest:OfficeRoom,account:Account,now:Date)->SectionBlock? {
        guard Self(latest,group:group,selected:recipients,account:account,now:now)==self,
              let current=latest.groups?.first(where:{$0.id==group}) else {return nil}
        return latest.decision(kind,current,recipients)
    }
}

extension OfficeScreen {
    func reviewReply(_ group:String,selected targets:Set<String>)->OfficeDelivery? {
        guard valid,!failed,!working,selected==group,let room=studio,location == .room(room.id),
              let account=desk.account else {return nil}
        return OfficeDelivery(room,group:group,selected:targets,account:account,now:serverNow)
    }

    @discardableResult
    func confirmReply(_ review:OfficeDelivery) async->Bool {
        guard !checking,reviewReply(review.group,selected:review.recipients)==review else {return false}
        // Re-read after the person has reviewed. The service also checks the
        // room version, group revision and approved recipients at delivery.
        guard await run(OfficeLocation.room(review.room).fetch),valid,!Task.isCancelled,
              selected==review.group,let latest=studio,let account=desk.account,
              let command=review.command(in:latest,account:account,now:serverNow) else {
            if valid && !failed {desk.message=String(localized:"The reply or recipients changed. Review this group again.")}
            return false
        }
        return await run(command)
    }
}
