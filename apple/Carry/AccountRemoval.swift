import Foundation

struct RemovalReceipt:Codable,Equatable {
    struct Step:Codable,Identifiable,Equatable {
        let part,state:String
        let updated,reviewBy:Int64
        var id:String {part}
    }
    let removedAt,expires:Int64
    let workerReview,providerReview,backupReview:Bool
    var steps:[Step]?

    var confirmed:Bool {
        guard removedAt>0,expires>removedAt else {return false}
        // Earlier services returned only the receipt and review flags.
        guard let steps else {return true}
        return Set(steps.map(\.part)).count==steps.count &&
            steps.contains(where:{$0.part=="workspace" && $0.state=="removed"})
    }
    var items:[Step] {
        var list=steps ?? [Step(part:"workspace",state:"removed",updated:removedAt,reviewBy:removedAt)]
        // A partial report from an older service must not hide a pending review.
        for (part,due) in [("provider",providerReview),("workers",workerReview),("backups",backupReview)]
            where due && !list.contains(where:{$0.part==part}) {
            list.append(Step(part:part,state:"waiting",updated:removedAt,reviewBy:0))
        }
        return list
    }
}

struct RemovalReview {
    let original,verified:Session
    let reference:String
    let details:AccountDetails
    let expires:Date
    var ticket:RemovalTicket {RemovalTicket(original,reference:reference)}
}

enum RemovalIssue:LocalizedError {
    case review,expired,unconfirmed,storage
    var errorDescription:String? {
        switch self {
        case .review:return "The account changed. Review the latest information and sign in again before deleting."
        case .expired:return "Sign in again to verify this account before deleting."
        case .unconfirmed:return "Deletion hasn’t been confirmed. Check the saved reference when connected. Your device copy stays locked."
        case .storage:return "Carry couldn’t finish clearing this device. Free up space, then check deletion status again."
        }
    }
}

extension Desk {
    private func endVerification(_ original:Session,reference:String,verified:Session?)async {
        await Task {
            let request=AccountAction(kind:"cancel",owner:original.owner,reference:reference)
            _=try? await Service.shared.post(AccountRequest(change:request),at:original.origin,token:original.token)
            if let verified,verified != original,verified.fileKey==original.fileKey {
                _=try? await Service.shared.post(Call(action:"signOut",everywhere:false),at:verified.origin,token:verified.token)
            }
        }.value
    }

    func beginRemoval() async throws ->RemovalReview {
        guard let original=session,let account,original.owner==account.owner,!busy,!locked,stored,
              original.origin==Service.defaultOrigin else {throw CarryIssue.wrongAccount}
        let reference=newID()
        var verified:Session?
        do {
            let request=AccountAction(kind:"prepare",owner:original.owner,reference:reference)
            let before=try await accountRequest(request)
            guard before.accountInfo?.owner==original.owner,before.accountInfo?.device==account.device else {
                throw CarryIssue.wrongAccount
            }
            let start=Date()
            let access=try await verifyAccount(original)
            verified=access
            let review=AccountAction(kind:"review",owner:original.owner,reference:reference)
            let after=try await accountRequest(review,as:access)
            try Task.checkCancellation()
            guard session==original,!locked,stored,let info=after.accountInfo,info.identity==account.identity,
                  info.owner==original.owner,info.device != account.device,access != original,
                  access.fileKey==original.fileKey else {throw CarryIssue.wrongAccount}
            guard info.fresh==true else {throw RemovalIssue.expired}
            let until=min(info.verifiedUntil?.asDate ?? .distantFuture,start.addingTimeInterval(5*60))
            return RemovalReview(original:original,verified:access,reference:reference,details:info,expires:until)
        } catch {
            await endVerification(original,reference:reference,verified:verified)
            throw error
        }
    }

    func cancelRemoval(_ review:RemovalReview)async {
        await endVerification(review.original,reference:review.reference,verified:review.verified)
    }

    func confirmRemoval(_ review:RemovalReview,includingOwnedProjects:Bool)async throws ->RemovalTicket {
        let original=review.original
        guard includingOwnedProjects,session==original,!locked,stored,
              review.details.owner==original.owner,review.details.fresh==true,
              review.details.device != account?.device,review.verified.fileKey==original.fileKey,
              review.verified != original else {throw RemovalIssue.review}
        guard review.expires>Date() else {throw RemovalIssue.expired}
        try Task.checkCancellation()
        let ticket=review.ticket
        // Without a durable reference we could not recover a lost reply.
        try files.record(ticket)
        let command=AccountAction(kind:"remove",owner:original.owner,revision:review.details.revision,
                                  reference:review.reference,confirmation:"DELETE",removeOwnedProjects:true)
        do {
            let result=try await accountRequest(command,as:review.verified)
            guard let receipt=result.removal,receipt.confirmed else {throw RemovalIssue.unconfirmed}
            return try finishRemoval(ticket,receipt:receipt)
        } catch {
            if case let CarryIssue.service(code,_)=error,["changed","wrong_owner","verify","signed_out","storage","invalid"].contains(code) {
                try? files.record(ticket,forget:true)
                if code=="changed" {throw RemovalIssue.review}
                if code=="verify" || code=="signed_out" {throw RemovalIssue.expired}
                throw error
            }
            if case RemovalIssue.storage=error {throw error}
            // A timeout can follow a successful commit. Never send the
            // destructive call a second time just to learn its outcome.
            lockUncertainRemoval(ticket)
            if let settled=try? await checkRemoval(ticket) {return settled}
            throw RemovalIssue.unconfirmed
        }
    }

    @discardableResult
    func checkRemoval(_ ticket:RemovalTicket)async throws ->RemovalTicket? {
        guard ticket.valid,let existing=try files.removals().first(where:{$0.id==ticket.id}),
              existing.fileKey==ticket.fileKey,existing.origin==ticket.origin else {throw CarryIssue.wrongAccount}
        if let saved=existing.receipt,!existing.cleared {
            return try finishRemoval(existing,receipt:saved)
        }
        if let reference=existing.reference {
            let request=AccountRequest(change:AccountAction(kind:"status",reference:reference))
            let result=try await Service.shared.post(request,at:existing.origin)
            guard let receipt=result.removal,receipt.confirmed else {throw RemovalIssue.unconfirmed}
            return try finishRemoval(existing,receipt:receipt)
        }
        guard let check=existing.check else {throw CarryIssue.wrongAccount}
        let request=AccountRequest(change:AccountAction(kind:"deviceRemoval",check:check))
        let reply=try await Service.shared.post(request,at:existing.origin)
        guard let removed=reply.deviceRemoved else {throw RemovalIssue.unconfirmed}
        if removed {try clearRemovedAccount(existing)}
        try files.record(existing,forget:true)
        return nil
    }

    private func finishRemoval(_ ticket:RemovalTicket,receipt:RemovalReceipt)throws ->RemovalTicket {
        guard ticket.valid,receipt.confirmed else {throw RemovalIssue.unconfirmed}
        var item=ticket
        item.receipt=receipt
        if !item.cleared {
            try? files.record(item)
            do {try clearRemovedAccount(item)}
            catch {reloadRemovalTickets();throw RemovalIssue.storage}
            item.cleared=true
        }
        do {try files.record(item)}
        catch {reloadRemovalTickets();throw RemovalIssue.storage}
        reloadRemovalTickets()
        return item
    }

    func reconcileRemovals()async {
        guard !checkingRemoval,let tickets=try? files.removals(),!tickets.isEmpty else {return}
        checkingRemoval=true
        defer {checkingRemoval=false;reloadRemovalTickets()}
        for ticket in tickets where ticket.valid {
            if ticket.expires<Date() && (ticket.cleared || ticket.receipt==nil) {
                try? files.record(ticket,forget:true)
            } else if !ticket.cleared {
                _=try? await checkRemoval(ticket)
            }
        }
    }
}
