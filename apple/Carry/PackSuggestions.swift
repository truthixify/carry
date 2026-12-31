import Foundation

extension PackProposal {
    // Offer another whole task inside the selected project. The user must
    // choose the new goal and review its dependencies before any transfer.
    func smaller(in book:Notebook,available:[String:Int],free:Int,now:Date=Date())->PackProposal? {
        guard !fits || freeNeeded>free,options.valid,
              let account=book.account,let space=account.spaces.first(where:{$0.id==note.space}),
              book.note(note.id)?.space==space.id else {return nil}
        let candidates=account.notes.filter{
            $0.space==space.id && ($0.id==note.id || space.details.items[$0.id]?.private != true)
        }
        var request=options
        request.extra=[];request.include=[]
        request.exercise=nil;request.practice=nil;request.lecture=nil
        func offer(_ other:Note,task:ProjectTask?)->PackProposal? {
            request.task=task?.id
            request.goal=task?.title ?? String(localized:"Review saved notes")
            let plan=PackProposal(other,options:request,book:book,available:available,now:now)
            guard plan.fits,plan.freeNeeded<=free,plan.items.count<=500 else {return nil}
            return plan
        }
        let tasks=space.details.tasks.filter{!$0.done && $0.id != options.task && $0.note != nil}
            .sorted{($0.due ?? "9999-12-31",$0.id)<($1.due ?? "9999-12-31",$1.id)}
        for task in tasks {
            guard let other=candidates.first(where:{$0.id==task.note}),
                  let outcome=offer(other,task:task) else {continue}
            return outcome
        }
        // A note-only session still includes its attachments and cited
        // readings. It never downgrades an existing dependency to an extra.
        for other in candidates where other.id != note.id {
            if let outcome=offer(other,task:nil) {return outcome}
        }
        if options.task != nil || options.exercise != nil || options.practice != nil ||
            options.lecture != nil || !options.include.isEmpty || !options.extra.isEmpty {
            return offer(note,task:nil)
        }
        return nil
    }
}

extension StudyPack {
    var failedReadings:[PackEntry] {entries.filter{progress[$0.key]?.issue != nil}}
    var remainingEstimate:Int {
        entries.reduce(PackBudget.overhead){amount,item in
            let receipt=progress[item.key]
            let verified=receipt?.opened != nil && receipt?.issue==nil
            let count=min(item.meta.bytes,max(0,receipt?.offset ?? 0))
            return amount+(verified ? 0:PackBudget.cost(item.meta.bytes-count))
        }
    }
}
