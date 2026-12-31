import Foundation

// The last working stretch matters after Pause, Finish or an early break.
// A fixed release instant survives repeated reconciliations and relaunch.
// A completed countdown already had its own scheduled delivery time.
struct FocusDelivery {
    private let last:DateInterval?
    private let activeSince:Date?
    private let sent:[AlertRef:Int64]
    let end:Date?

    init(_ book:Notebook,now:Date) {
        let history=book.focusHistory
        let timer=history.first{!$0.finished}
        let active=timer.flatMap{t -> FocusRecord? in
            guard t.phase == .work,!t.paused,t.released != true,
                  !t.ended(at:now.alertMS) else {return nil}
            return t
        }
        end=active.map{$0.limit>0 ? ($0.since+$0.limit-$0.spent).asDate:.distantFuture}
        activeSince=active.map{t in
            (t.log.last{["start","advance","resume"].contains($0.kind)}?.at ?? t.since).asDate
        }
        last=history.compactMap{t -> DateInterval? in
            guard t.released != true else {return nil}
            let boundary:Int64
            if t.paused,t.phase == .work {boundary=t.since}
            else if let work=t.intervals.last(where:{$0.phase == .work}) {boundary=work.at}
            else {return nil}
            guard boundary<=now.alertMS,
                  let position=t.log.lastIndex(where:{$0.at==boundary && ["pause","advance","finish"].contains($0.kind)}) else {return nil}
            let before=t.log[..<position]
            guard let resumed=before.last(where:{["pause","start","advance","resume"].contains($0.kind)}),
                  resumed.kind != "pause",resumed.at<boundary else {return nil}
            return DateInterval(start:resumed.at.asDate,end:boundary.asDate)
        }.max{$0.end<$1.end}
        let issued=book.alertJournal.accepted.filter{$0.at<=now.alertMS && $0.expires>now.alertMS}
        sent=Dictionary(issued.flatMap{r in r.refs.map{($0,r.at)}},uniquingKeysWith:max)
    }

    func issued(_ event:AlertOccurrence)->Bool {
        guard let stamp=sent[event.ref] else {return false}
        return stamp>=event.time.alertMS
    }
    func release(_ scheduled:Date)->Date {
        var date=scheduled
        if let last,last.start<=date,date<last.end {
            date=last.end.addingTimeInterval(10)
        }
        if let start=activeSince,let end,start<=date,date<end {return end}
        return date
    }
}

extension AlertOccurrence {
    var incomingUpdate:Bool {
        message != nil || (ref.origin == .local && (family == .sync || (family == .offline && ref.index==1)))
    }
    var acknowledgedUpdate:Bool {
        guard incomingUpdate,let mark else {return false}
        if mark.snoozed==nil && mark.read {return true}
        return mark.history.contains{entry in
            ["observe","dismiss","open","read"].contains(entry.action) &&
                (mark.snoozed.map{entry.at >= $0} ?? true)
        }
    }
}
