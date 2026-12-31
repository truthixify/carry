import Foundation

extension Notebook {
    // A failed upload stays attached to the exact operation and local
    // original. Never infer a new destination from the selected project.
    func captureDestinationAvailable(_ clip:QueuedClip)->Bool {
        guard let account,clip.valid(for:account.owner),let command=clip.call.command else {return false}
        guard let id=command.space else {return command.task==nil}
        guard let space=account.spaces.first(where:{$0.id==id}) else {return false}
        if let task=command.task {
            guard let item=space.details.tasks.first(where:{$0.id==task}) else {return false}
            if let note=item.note {return self.note(note)?.space==space.id}
        }
        return true
    }

    func captureNotice(_ clip:QueuedClip,now:Date)->AlertOccurrence? {
        guard let account,clip.device==account.device,let entry=delivery(clip),
              entry.owner==owner,entry.device==account.device,entry.target==clip.id,
              entry.kind=="Capture",entry.confirmed==nil,entry.held || clip.problem != nil,
              let captured=clip.call.command?.capturedAt else {return nil}
        let when=entry.held ? entry.changed:captured.asDate
        let ref=AlertRef(origin:.local,id:clip.id,version:max(1,entry.attempts))
        let expires=when.addingTimeInterval(14*86400)
        guard expires>now else {return nil}
        return AlertOccurrence(id:ref.key(owner),ref:ref,family:.sync,title:String(localized:"A capture needs attention"),
            detail:String(localized:"Review this device’s upload."),space:entry.space,when:when,expiry:expires,
            devices:[account.device],needed:true,privateEvent:true)
    }

    func captureForNotice(_ ref:AlertRef,now:Date=Date())->QueuedClip? {
        guard ref.origin == .local,let item=clips.first(where:{$0.id==ref.id}),
              captureNotice(item,now:now)?.ref==ref else {return nil}
        return item
    }
}
