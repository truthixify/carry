import Foundation

extension ICalendar {
    struct ReturnDate:Identifiable {
        let item:AgendaOccurrence
        let overlaps:Bool
        var id:String {item.id}
        var reminders:[Date] {
            let base=item.value.due?.instant(deadline:true,adjustGap:true) ?? item.when
            return Set(item.value.reminders).sorted(by:>).map{base.addingTimeInterval(-Double($0)*60)}
        }
    }
    struct Change:Identifiable {
        let id:String
        let title:String
        let original:AgendaSeries?
        var commands:[AgendaCommand]=[]
        var returns:[ReturnDate]=[]
        var excluded=Set<Int>()
        var unmatched=false
        var notices:[String]=[]
        var detail=""
        var projected:AgendaSeries?
        var previous:AgendaSource? {original?.segments.first?.value.source}
        var confirmation:String {
            if commands.isEmpty {return notices.isEmpty ? "Already imported":"Kept unchanged"}
            if commands.first?.kind == .undo {return "Restore removed series"}
            if commands.first?.kind == .remove {return "Remove from schedule"}
            return original==nil ? "Add":"Update"
        }
        mutating func propose(_ command:AgendaCommand,at now:Date)throws {
            let next=try command.applying(to:projected ?? original,undo:nil,operation:newID(),now:now)
            commands.append(command)
            projected=next
        }
    }

    struct Review {
        let name:String
        let space:String
        let entries:[Change]
        let notices:[String]
        let original:[AgendaSeries]
        let owner:String
        let device:String?

        init(_ file:File,name:String,space:String,book:Notebook,zone:TimeZone,now:Date=Date())throws {
            let name=name.trimmingCharacters(in:.whitespacesAndNewlines)
            guard !name.isEmpty,name.utf16.count<=120 else {throw Issue("Name the calendar before importing.")}
            guard book.agenda.valid(for:book.account),
                  book.account?.spaces.contains(where:{$0.id==space}) ?? (space==AgendaStore.local)
                else {throw CarryIssue.wrongAccount}
            self.name=name
            self.space=space
            owner=book.owner
            device=book.account?.device
            let current=book.events
            original=current
            let related=current.filter{$0.space==space && $0.segments.first?.value.source?.calendar==name}
            let existing=related.filter{$0.removed != true}
            let grouped=Dictionary(grouping:file.events,by:\.uid)
            var result:[Change]=[],warnings=file.notices
            for uid in grouped.keys.sorted() {
                guard let group=grouped[uid] else {continue}
                let active=existing.filter{$0.segments.first?.value.source?.uid==uid}
                let matches=active.isEmpty ? related.filter{$0.segments.first?.value.source?.uid==uid}:active
                guard matches.count<=1 else {
                    warnings.append("More than one saved series has this event ID. Check the calendar before importing.")
                    continue
                }
                let prior=matches.first
                let title=group.first{$0.occurrence==nil}?.title ?? prior?.segments.first?.value.title ?? "Calendar item"
                do {
                    var change=Change(id:uid,title:title,original:prior)
                    try Self.reconcile(group,into:&change,name:name,space:space,zone:zone,now:now)
                    if !file.protectedIDs.contains(uid) {
                        try Self.findReturns(in:&change,among:current,zone:zone)
                    }
                    if let item=change.projected?.occurrence(0,in:zone),item.blocksTime,
                       current.contains(where:{$0.id != item.entry && !$0.occurrences(in:DateInterval(start:item.when,end:item.end),zone:zone).filter(\.blocksTime).isEmpty}) {
                        change.notices.append("Overlaps an existing commitment.")
                    }
                    result.append(change)
                } catch {warnings.append(title+" · "+error.localizedDescription)}
            }
            // A file can be a partial export. Absence alone is never consent
            // to erase an event, even after a previous complete timetable.
            for old in existing {
                guard let value=old.segments.first?.value,let source=value.source,
                      grouped[source.uid]==nil,!file.protectedIDs.contains(source.uid) else {continue}
                var missing=Change(id:source.uid,title:value.title,original:old)
                missing.notices.append("Missing from this file. Leave unchecked to keep the saved series.")
                try missing.propose(AgendaCommand(kind:.remove,id:old.id,space:space,version:old.version),at:now)
                result.append(missing)
            }
            entries=result.sorted{$0.title.localizedCaseInsensitiveCompare($1.title) == .orderedAscending}
            notices=warnings
        }

        func accepted(_ selected:Set<String>,book:Notebook,reopening:Set<String>=[])throws ->[AgendaCommand] {
            guard book.owner==owner,book.account?.device==device,book.agenda.valid(for:book.account),
                  book.account?.spaces.contains(where:{$0.id==space}) ?? (space==AgendaStore.local),
                  book.events==original else {throw Issue("Your schedule changed. Review this file again.")}
            var planned:[AgendaCommand]=[]
            var remaining=reopening
            for entry in entries where selected.contains(entry.id) {
                planned+=entry.commands
                // Reopen only the individual dates the owner selected in this
                // preview. A mark advances the version for the next date.
                guard let projected=entry.projected else {continue}
                var version=projected.version
                for date in entry.returns where remaining.remove(date.id) != nil {
                    var command=AgendaCommand.mark(.open,date.item,next:date.item.progress?.next ?? "")
                    command.version=version
                    planned.append(command)
                    version+=1
                }
            }
            guard remaining.isEmpty,selected.isSubset(of:Set(entries.map(\.id))) else {
                throw Issue("Your schedule changed. Review this file again.")
            }
            guard !planned.isEmpty else {throw Issue("Choose the changes to apply.")}
            guard planned.count<=1000 else {throw Issue("Import fewer items at a time.")}
            return planned
        }

        // Compare the imported fields only. Personal reminder choices and
        // completed work belong to the owner and survive a revised file.
        static func fingerprint(_ value:AgendaValue)throws->String {
            let stable=AgendaValue(kind:value.kind,title:value.title,start:value.start,minutes:value.minutes,
                                   rule:value.rule,private:true)
            let encoder=JSONEncoder()
            encoder.outputFormatting=[.sortedKeys]
            return ICalendar.digest(String(decoding:try encoder.encode(stable),as:UTF8.self))
        }
        static func same(_ a:AgendaStamp,_ b:AgendaStamp)->Bool {
            if a.minute==nil || b.minute==nil {return a.minute==b.minute && a.day==b.day}
            return a.instant() != nil && a.instant()==b.instant()
        }
        static func index(_ stamp:AgendaStamp,in series:AgendaSeries)->Int? {
            for (n,segment) in series.segments.enumerated() {
                let upper=n+1<series.segments.count ? series.segments[n+1].index:100001
                let date=stamp.instant().map{Calendar.agenda(segment.value.start.timeZone ?? .current).dayKey($0)}
                let first=segment.firstIndex(onOrAfter:stamp.minute==nil ? stamp.day:(date ?? stamp.day),limit:upper)
                if first<upper,let original=segment.stamp(at:first),same(original,stamp) {return first}
            }
            return nil
        }
        // Past skips may be personal choices or exclusions from a previous
        // file. Never infer consent to reopen one from a revised timetable.
        private static func findReturns(in change:inout Change,among current:[AgendaSeries],zone:TimeZone)throws {
            guard !change.unmatched,let old=change.original,let series=change.projected,series.removed != true,
                  let source=change.previous else {return}
            var prior=old
            prior.removed=nil
            var seen=Set<Int>()
            for record in prior.history.reversed() where seen.insert(record.index).inserted {
                guard record.status == .skipped || record.status == .cancelled,
                      !change.excluded.contains(record.index),
                      let before=prior.occurrence(record.index,in:zone),
                      let date=series.occurrence(record.index,in:zone),
                      let next=date.value.source,next.uid==source.uid,next.calendar==source.calendar,
                      next.sequence>(before.value.source?.sequence ?? source.sequence) else {continue}
                if before.exception,try fingerprint(before.value) != before.value.source?.fingerprint {continue}
                let interval=DateInterval(start:date.when,end:date.end)
                let overlap=current.contains { other in
                    let renewed=other.id==series.id ? series:other
                    return renewed.occurrences(in:interval,zone:zone).contains{$0.blocksTime && $0.id != date.id}
                }
                change.returns.append(ReturnDate(item:date,overlaps:overlap))
            }
            change.returns.sort{$0.item.when<$1.item.when}
        }
        static func reconcile(_ group:[Event],into change:inout Change,name:String,space:String,zone:TimeZone,now:Date)throws {
            let roots=group.filter{$0.occurrence==nil}.sorted{$0.sequence>$1.sequence}
            let changes=group.filter{$0.occurrence != nil}
            guard let root=roots.first ?? changes.first else {return}
            var old=change.original
            guard roots.filter({$0.sequence==root.sequence && $0.fingerprint != root.fingerprint}).isEmpty else {
                throw Issue("Two different events have this ID and version. Check the source.")
            }
            if roots.count>1 {change.notices.append("Duplicate event IDs in this file. Only the newest version is considered.")}
            let id=old?.id ?? newID()
            if let saved=old,saved.removed==true {
                guard !roots.isEmpty,!root.cancelled,let source=change.previous,root.sequence>source.sequence,
                      let last=saved.last else {
                    change.notices.append("Already removed. Check the latest version before restoring it.")
                    return
                }
                change.notices.append("Restores the saved series and its history. Check the dates and reminders.")
                try change.propose(AgendaCommand(kind:.undo,id:id,space:space,version:saved.version,change:last),at:now)
                old=change.projected
            }
            func withSource(_ value:AgendaValue,_ event:Event)throws->AgendaValue {
                var copy=value
                copy.source=AgendaSource(calendar:name,uid:event.uid,sequence:event.sequence,
                    imported:Int64(now.timeIntervalSince1970*1000),fingerprint:try fingerprint(value))
                return copy
            }
            if !roots.isEmpty {
                if let previous=change.previous,previous.sequence>root.sequence {
                    change.notices.append("A newer version is already saved.")
                    return
                }
                if root.cancelled {
                    guard let old else {change.notices.append("Cancelled in the source calendar.");return}
                    change.notices.append("Source calendar cancelled this series. Check past completions before removing it.")
                    try change.propose(AgendaCommand(kind:.remove,id:id,space:space,version:old.version),at:now)
                    return
                }
                guard let first=root.start else {throw Issue("Missing start time.")}
                let duration=root.duration ?? 60
                if root.duration==nil {change.notices.append("No end time was supplied. Review the one-hour estimate.")}
                let existing=old?.segments.first?.value
                var value=existing ?? AgendaValue(kind:.class,title:root.title,start:first,minutes:duration,estimate:duration,
                    fixed:true,rule:root.rule,private:true)
                value.title=root.title
                value.start=first
                value.minutes=duration
                value.rule=root.rule
                value=try withSource(value,root)
                if let problem=value.problem {throw Issue(problem)}
                change.detail=first.display(in:zone)+" · "+zone.identifier+" · \(duration) min"
                if first.minute != nil,let sourceZone=first.timeZone,sourceZone != zone {
                    change.detail+="\\n"+first.display(in:sourceZone)+" · "+sourceZone.identifier
                }
                if let rule=root.rule {
                    change.detail+=" · "+rule.frequency.rawValue.capitalized
                    if let count=rule.count {change.detail+=" × \(count)"}
                    if let until=rule.until {change.detail+=" through "+until}
                }
                let previous=change.previous
                if previous?.fingerprint != value.source?.fingerprint || previous?.sequence != root.sequence {
                    if let existing,let prior=previous,try fingerprint(existing) != prior.fingerprint {
                        change.notices.append("You edited the series locally. Selecting this revision replaces its planned time and title.")
                    }
                    if let existing,existing.start != first {
                        change.notices.append("Moves from "+existing.start.display(in:zone)+". Check affected reminders.")
                    }
                    if let old,old.segments.count>1 {throw Issue("This series has local future changes. Review its dates before replacing it.")}
                    if let old,!old.exceptions.isEmpty {change.notices.append("Individual date changes will be kept.")}
                    try change.propose(.set(value,id:id,space:space,version:old?.version ?? 0),at:now)
                }
            }
            guard let base=change.projected ?? old else {throw Issue("Import the original series before its exceptions.")}
            let exclusions=root.occurrence==nil ? root.exclusion:[]
            var replacements:[Int:Event]=[:]
            for event in changes {
                guard let date=event.occurrence,let i=index(date,in:base) ?? old.flatMap({index(date,in:$0)}) else {
                    change.unmatched=true
                    change.notices.append("One exception could not be matched to its original date.")
                    continue
                }
                if let other=replacements[i] {
                    if other.sequence>event.sequence {continue}
                    if other.sequence==event.sequence && other.fingerprint != event.fingerprint {throw Issue("Conflicting changes for one occurrence.")}
                }
                replacements[i]=event
            }
            var omitted=Set<Int>()
            for date in exclusions {
                guard let i=index(date,in:base) else {
                    change.unmatched=true
                    change.notices.append("One excluded date does not match this series.")
                    continue
                }
                if replacements[i]==nil {omitted.insert(i)}
            }
            change.excluded=omitted.union(replacements.compactMap{$0.value.cancelled ? $0.key:nil})
            for position in omitted.union(replacements.keys).sorted() {
                let series=change.projected ?? base
                guard let item=series.occurrence(position,in:zone) else {throw Issue("Check the changed date range.")}
                let event=replacements[position]
                if let version=item.value.source?.sequence,(event?.sequence ?? root.sequence)<version {
                    change.notices.append("Kept a more recent change on "+item.original.day+".")
                    continue
                }
                if item.state == .done {change.notices.append("Kept the completion on "+item.original.day+".");continue}
                if item.exception,let source=item.value.source,try fingerprint(item.value) != source.fingerprint {
                    change.notices.append("Kept your local exception on "+item.original.day+".")
                    continue
                }
                if event==nil || event?.cancelled==true {
                    let state:AgendaState=event==nil ? .skipped:.cancelled
                    if item.state != state {
                        change.notices.append((event==nil ? "Excludes ":"Cancels ")+item.original.day+".")
                        try change.propose(.mark(state,item,next:item.progress?.next ?? ""),at:now)
                    }
                } else if let event,let start=event.start {
                    var moved=item.value
                    moved.start=start
                    moved.rule=event.future ? (event.rule ?? moved.rule):nil
                    if event.title != "Busy" {moved.title=event.title}
                    moved.minutes=event.duration ?? moved.minutes
                    moved=try withSource(moved,event)
                    if item.exception,moved.source?.fingerprint==item.value.source?.fingerprint,
                       moved.source?.sequence==item.value.source?.sequence {continue}
                    change.notices.append(item.original.day+" moves to "+start.display(in:zone)+".")
                    try change.propose(.set(moved,id:id,space:space,version:series.version,
                        scope:event.future ? .future:.once,at:item),at:now)
                }
            }
        }
    }
}
