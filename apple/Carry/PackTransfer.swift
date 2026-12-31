import Foundation

extension StudyPack {
    mutating func reserve(_ bytes:Int)throws {
        guard bytes>0,reserved==0,bytes<=remaining else {throw PackIssue.budget}
        reserved=bytes
    }
    mutating func settle(_ traffic:TrafficBytes,finished:Bool) {
        if !finished {uncertain+=max(0,reserved-traffic.total)}
        spent+=traffic.total
        reserved=0
    }
    func missingCost(_ files:PackFiles)->Int {
        entries.reduce(PackBudget.overhead){sum,item in
            if (try? files.verify(item)) != nil {return sum}
            return sum+PackBudget.cost(item.meta.bytes-files.prefix(item,in:self).count)
        }
    }
}

extension Desk {
    var packFiles:PackFiles? {
        guard let session,!session.expired,!locked,session.owner==account?.owner else {return nil}
        return PackFiles(session,root:files.directory)
    }
    func packState(_ value:StudyPack)->PackPhase {
        if value.state == .removed {return .removed}
        if !value.current(book) {return .outdated}
        if value.state == .ready && !verifiedPacks.contains(value.id) {return .outdated}
        if value.state == .preparing && transferring != value.id {return .paused}
        return value.state
    }
    func packSizes(_ files:PackFiles,items:[PackEntry]) async ->[String:Int] {
        await Task.detached(priority:.utility){
            var result=[String:Int]()
            for item in items where (try? files.verify(item)) != nil {result[item.key]=item.meta.bytes}
            return result
        }.value
    }
    @discardableResult
    func persistPack(_ value:StudyPack)->Bool {
        guard files.window==nil,value.owner==session?.owner else {return false}
        return changeBook(clearMessage:false){try $0.recordPack(value)}
    }
    func checkPacks(_ id:String?=nil) async {
        guard files.window==nil,let vault=packFiles,let active=session else {return}
        let selected=book.offlinePacks.filter{($0.id==id || id==nil) && $0.state != .removed}
        for var value in selected where transferring != value.id {
            guard active==session,!locked,stored,!Task.isCancelled else {return}
            guard !reportingPacks.contains(value.id),!checkingPacks.contains(value.id),
                  let live=book.pack(value.id),live.sequence==value.sequence else {continue}
            value=live
            checkingPacks.insert(value.id)
            defer {checkingPacks.remove(value.id)}
            let before=value.sequence
            do {
                if !value.current(book) {
                    if value.state != .outdated {throw PackIssue.stale}
                    continue
                }
                if value.state == .preparing {
                    value.update(.paused,"Preparation was interrupted. Resume to check the last saved part.")
                    persistPack(value)
                    continue
                }
                guard value.state == .ready || id != nil else {continue}
                let disk=try files.read(active)
                try value.localCheck(disk)
                var failures:[String]=[]
                for item in value.entries {
                    guard active==session,!locked,stored,!Task.isCancelled else {return}
                    let checking=value
                    let receipt=await Task.detached(priority:.utility){vault.checkedReceipt(item,in:checking)}.value
                    value.progress[item.key]=receipt
                    if let issue=receipt.issue {failures.append(item.meta.name+" · "+issue.localizedDescription)}
                }
                guard session==active,!locked,stored,!Task.isCancelled,book.pack(value.id)?.sequence==before,
                      transferring != value.id else {continue}
                guard value.current(book) else {throw PackIssue.stale}
                if let first=failures.first {
                    verifiedPacks.remove(value.id)
                    value.update(.incomplete,first)
                    persistPack(value)
                } else {
                    if value.state != .ready || id != nil {value.update(.ready)}
                    else {value.statusTime=value.statusTime ?? value.checked;value.checked=Date()}
                    if persistPack(value) {verifiedPacks.insert(value.id)}
                }
            } catch {
                guard session==active,!locked,book.pack(value.id)?.sequence==before,transferring != value.id else {continue}
                verifiedPacks.remove(value.id)
                let reason=error as? PackIssue ?? .local
                value.update(reason == .stale ? .outdated:.incomplete,reason.localizedDescription)
                persistPack(value)
            }
        }
    }

    func preparePack(_ proposal:PackProposal) async {
        guard let vault=packFiles,transferring==nil,files.window==nil,stored,!locked else {return}
        do {
            try vault.prepare()
            guard vault.available>=proposal.freeNeeded else {throw PackIssue.storage}
            let value=try proposal.prepare(book)
            guard value.current(book),persistPack(value) else {return}
            packSelection=value.id
            await resumePack(value.id)
        } catch {message=(error as? PackIssue ?? .storage).localizedDescription}
    }
    func pausePack() {pauseRequested=true}

    func resumePack(_ id:String) async {
        guard let session,let vault=packFiles,files.window==nil,transferring==nil,stored,!locked,
              !checkingPacks.contains(id),!reportingPacks.contains(id),
              var pack=book.pack(id),pack.state != .removed,pack.owner==session.owner else {return}
        guard pack.device==account?.device else {message="Recheck this pack under the current sign-in before continuing.";return}
        pauseRequested=false;transferring=id
        defer {transferring=nil;pauseRequested=false}
        var label=""
        verifiedPacks.remove(id)
        pack.update(.preparing)
        guard persistPack(pack) else {return}
        do {
            try vault.prepare()
            try pack.localCheck(files.read(session))
            let staged=pack
            let required=await Task.detached(priority:.utility){staged.missingCost(vault)}.value
            guard required<=pack.remaining else {throw PackIssue.budget}
            for item in pack.entries {
                label=item.meta.name+" · "
                guard activePack(pack,session) else {throw PackIssue.stale}
                guard !pauseRequested,!Task.isCancelled else {throw CancellationError()}
                let existing=await Task.detached(priority:.utility){(try? vault.verify(item)) != nil}.value
                if !existing {
                    var offset=vault.prefix(item,in:pack).count
                    while offset<item.meta.bytes {
                        guard activePack(pack,session) else {throw PackIssue.stale}
                        guard !pauseRequested,!Task.isCancelled else {throw CancellationError()}
                        guard !pack.options.wifiOnly || TransferPath.shared.wifi else {throw PackIssue.wifi}
                        guard vault.available>=item.meta.bytes*2-offset+524288 else {throw PackIssue.storage}
                        let call=PackRange(owner:pack.owner,file:item.meta,offset:offset)
                        try pack.reserve(PackBudget.cost(call.length))
                        pack.progress[item.key,default:PackReceipt()].attempts+=1
                        guard persistPack(pack) else {return}
                        let meter=ServiceMeasure()
                        let reply:Reply
                        do {
                            reply=try await Service.shared.post(call,at:session.origin,token:session.token,
                                    measure:meter,unmetered:pack.options.wifiOnly)
                            pack.settle(meter.value,finished:true)
                        } catch {
                            pack.settle(meter.value,finished:meter.value.payloadReceived>0)
                            throw error
                        }
                        guard activePack(pack,session) else {throw PackIssue.stale}
                        guard let part=reply.filePart else {throw PackIssue.corrupt}
                        let previous=pack
                        let receipt=try await Task.detached(priority:.utility){try vault.append(part,for:item,in:previous)}.value
                        guard activePack(pack,session) else {throw PackIssue.stale}
                        pack.progress[item.key]=receipt
                        pack.downloaded+=part.data.count
                        offset=receipt.offset
                        guard persistPack(pack) else {return}
                    }
                    let final=pack
                    try await Task.detached(priority:.utility){try vault.finish(item,in:final)}.value
                }
                guard activePack(pack,session) else {throw PackIssue.stale}
                let opened=Date()
                pack.progress[item.key]=PackReceipt(offset:item.meta.bytes,hash:item.meta.digest,opened:opened,
                    attempts:pack.progress[item.key]?.attempts ?? 0,checked:opened)
                guard persistPack(pack) else {return}
            }
            label=""
            guard activePack(pack,session) else {throw PackIssue.stale}
            let disk=try files.read(session)
            try pack.localCheck(disk)
            for item in pack.entries {
                label=item.meta.name+" · "
                try await Task.detached(priority:.utility){try vault.verify(item)}.value
            }
            guard activePack(pack,session) else {throw PackIssue.stale}
            pack.update(.ready)
            if persistPack(pack) {verifiedPacks.insert(pack.id);message="Checked on this "+self.label+"."}
        } catch {
            guard self.session==session,!locked,stored else {return}
            let issue:PackIssue
            switch error {
            case let value as PackIssue:issue=value
            case CarryIssue.service(let code,_) where ["signed_out","wrong_owner","missing","stale","file_access","source_version"].contains(code):issue = .stale
            case is CancellationError:
                pack.update(.paused,"Paused after the last verified part.");persistPack(pack);return
            case is CocoaError:issue = .storage
            default:issue = .network
            }
            let state:PackPhase=issue == .stale ? .outdated:issue == .wifi || issue == .network ? .paused:.incomplete
            pack.update(state,label+issue.localizedDescription)
            guard persistPack(pack) else {return}
            if case let CarryIssue.service(code,_)=error,["signed_out","wrong_owner"].contains(code) {
                await refresh(quiet:true)
                return
            }
        }
        if !pauseRequested,!Task.isCancelled {await reportOffline(id)}
    }
    private func activePack(_ pack:StudyPack,_ active:Session)->Bool {
        active==session && !active.expired && !locked && stored && pack.current(book) &&
            book.pack(pack.id)?.sequence==pack.sequence && transferring==pack.id
    }

    func reportOffline(_ id:String) async {
        guard files.window==nil,!locked,stored,let session,!session.expired,!checkingPacks.contains(id),var value=book.pack(id),
              value.device==account?.device,value.owner==session.owner,value.sequence>0,
              value.reported != value.sequence,value.state != .preparing,value.reserved==0,
              value.state != .ready || packState(value) == .ready,
              !value.options.wifiOnly || TransferPath.shared.wifi,!reportingPacks.contains(id),
              (try? value.reserve(PackBudget.overhead)) != nil else {return}
        reportingPacks.insert(id)
        defer {reportingPacks.remove(id)}
        guard persistPack(value) else {return}
        let meter=ServiceMeasure()
        do {
            let result=try await Service.shared.post(value.report,at:session.origin,token:session.token,measure:meter,unmetered:value.options.wifiOnly)
            guard let remote=result.packStatus,remote.device==value.device,remote.pack==id,remote.state==value.state,
                  remote.sequence==value.sequence,remote.note==value.note,remote.space==value.space,
                  remote.revision==value.revision else {throw CarryIssue.unconfirmed}
            value.reported=value.sequence
        } catch {
            if case let CarryIssue.service(code,_)=error,["signed_out","wrong_owner"].contains(code) {await refresh(quiet:true)}
        }
        guard self.session==session,!locked,book.pack(id)?.sequence==value.sequence else {return}
        value.settle(meter.value,finished:meter.value.payloadReceived>0)
        persistPack(value)
    }
    func removePack(_ id:String,extrasOnly:Bool,reviewed:Set<String>?=nil) async {
        guard let vault=packFiles,var value=book.pack(id),transferring==nil,!reportingPacks.contains(id),!checkingPacks.contains(id),files.window==nil else {return}
        let prior=value
        guard value.owner==session?.owner,!locked,stored,value.state != .removed else {return}
        var protected=Set<String>()
        if extrasOnly {
            guard let session,!session.expired,let held=try? files.protectedReadings(for:book,session:session) else {
                message=String(localized:"Storage changed. Review the files again.")
                return
            }
            protected=held
        }
        let discard=value.entries.filter{entry in
            !extrasOnly || (!entry.required && !protected.contains(entry.id) && (reviewed?.contains(entry.key) ?? true))
        }
        let removed=Set(discard.map(\.key))
        if extrasOnly && (discard.isEmpty || (reviewed != nil && reviewed != removed)) {
            message=String(localized:"These readings are still needed. Check the project before removing them.")
            return
        }
        value.entries.removeAll{removed.contains($0.key)}
        if extrasOnly {value.options.extra.subtract(discard.map{ $0.meta.file })}
        else {value.options.extra=[]}
        value.progress=value.progress.filter{!removed.contains($0.key)}
        value.update(extrasOnly ? .paused:.removed)
        verifiedPacks.remove(id)
        guard persistPack(value) else {return}
        do {
            try vault.remove(discard,from:prior,keeping:book.offlinePacks)
        } catch {message="Couldn’t clear every downloaded file. Check device storage."}
        if extrasOnly {await checkPacks(id)}
        else {packSelection=nil}
        await reportOffline(id)
    }
    func openPackNote(_ value:StudyPack) {
        guard value.hasAccess(book),stored,!locked else {return}
        select(value.note);panel=nil
    }

    func runExercise(_ pack:StudyPack) {
        guard !locked,stored,session?.expired==false,let active=book.pack(pack.id),active.sequence==pack.sequence,
              packState(active) == .ready,let exercise=active.exercise,exercise==pack.exercise,
              exercise.visible(in:book),book.spare.active==nil else {return}
        let request=ShortRequest(minutes:min(pack.options.minutes,60),input:.type,selected:[pack.space],offline:true)
        var plan=ShortPlan(request,book:book)
        plan.selected=[exercise];plan.reserved=exercise.seconds
        var run=ShortSession(plan)
        run.packID=pack.id
        if changeBook({$0.spare.runs.insert(run,at:0)}) {panel = .spare}
    }
}
