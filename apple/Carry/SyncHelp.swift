import SwiftUI

// Save a fixed category alongside failed delivery attempts. Free-form server
// responses and identifiers never become diagnostic fields.
enum SyncProblem:String,CaseIterable {
    case connection,confirmation,capacity,access,device,interrupted,review,service

    init(_ error:Error) {
        switch error {
        case is CancellationError,CarryIssue.cancelled:self = .interrupted
        case is URLError,CarryIssue.offline:self = .connection
        case CarryIssue.unconfirmed:self = .confirmation
        case CarryIssue.storage,CarryIssue.ink:self = .device
        case CarryIssue.expired,CarryIssue.wrongAccount:self = .access
        case let CarryIssue.service(code,_):
            switch code {
            case "quota","limit","size","capacity","sync_limit":self = .capacity
            case "forbidden","verify","signed_out","wrong_owner","retired":self = .access
            case "changed","closed","moved","id_reused","invalid","note_invalid":self = .review
            case "interrupted","upload_expired":self = .interrupted
            default:self = .service
            }
        default:self = .review
        }
    }
    var advice:String {
        switch self {
        case .connection:return "Reconnect before retrying. Keep the original on this device."
        case .confirmation:return "Check the receipt before sending anything again."
        case .capacity:return "Check usage and available space before retrying."
        case .access:return "Check your sign-in and project access."
        case .device:return "Check local storage. Keep Carry installed while you recover your work."
        case .interrupted:return "A transfer stopped. Check its last saved position before resuming."
        case .review:return "Review the waiting change and its source before you continue."
        case .service:return "Check service status and review the waiting change."
        }
    }
}

struct SyncHelp {
    struct Group:Identifiable {
        let problem:SyncProblem
        let count:Int
        var id:String {problem.rawValue}
    }
    let waiting,held,retried:Int
    let oldest:String?
    let groups:[Group]
    init(_ entries:[DeliveryEntry],owner:String,now:Date=Date()) {
        let current=entries.filter{$0.owner==owner && $0.confirmed==nil}
        waiting=current.count
        held=current.filter(\.held).count
        retried=current.filter{$0.attempts>1}.count
        if let first=current.compactMap(\.firstAttempt).min() {
            switch now.timeIntervalSince(first) {
            case ..<0:oldest=nil
            case ..<900:oldest="Under 15 minutes"
            case ..<3600:oldest="15 minutes to an hour"
            case ..<86400:oldest="One hour to a day"
            default:oldest="At least one day"
            }
        } else {oldest=nil}
        let known=current.compactMap{$0.failureCode.flatMap(SyncProblem.init(rawValue:))}
        groups=SyncProblem.allCases.compactMap {problem in
            let matches=known.filter{$0==problem}.count
            return matches>0 ? Group(problem:problem,count:matches):nil
        }
    }
    var diagnostics:[String] {
        var values=["Waiting for sync: \(waiting)","Paused changes: \(held)","Retried changes: \(retried)"]
        if let oldest {values.append("Oldest attempt: "+oldest)}
        for item in groups {values.append("Waiting after \(item.problem.rawValue): \(item.count)")}
        return values
    }
}

extension Desk {
    var syncHelp:SyncHelp? {
        guard case .workspace=helpScope,let session,account?.owner==session.owner else {return nil}
        return SyncHelp(book.activeChanges,owner:session.owner)
    }
}

struct SyncHelpRows:View {
    let summary:SyncHelp
    let region:AccountPreferences
    var body:some View {
        if summary.waiting>0 {
            LabeledContent("Waiting for sync",value:summary.waiting.formatted(.number.locale(region.locale)))
            if let delay=summary.oldest {LabeledContent("Oldest attempt",value:region.label(delay))}
            ForEach(summary.groups) {item in
                Text(LocalizedStringKey(item.problem.advice)).font(.callout)
            }
        }
    }
}
