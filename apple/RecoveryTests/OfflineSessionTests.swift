#if !targetEnvironment(simulator) || !DEBUG || !CARRY_RECOVERY
#error("Offline checks require the simulator-only recovery build.")
#endif
import XCTest
import CryptoKit
import PencilKit
import AVFAudio
@testable import Carry

// The XCTest host has no app Keychain. A random, single-run key in the
// parent test process protects the loopback test account between exits.
private struct TestSessionStore:SessionVault {
    let url:URL
    let key:SymmetricKey
    func session() throws ->Session? {
        guard FileManager.default.fileExists(atPath:url.path) else {return nil}
        let box=try AES.GCM.SealedBox(combined:Data(contentsOf:url))
        let session=try JSONDecoder().decode(Session.self,from:AES.GCM.open(box,using:key))
        guard session.origin=="http://127.0.0.1:42773" else {throw CarryIssue.invalidOrigin}
        return session
    }
    func replace(with session:Session?)throws {
        guard let session else {
            if FileManager.default.fileExists(atPath:url.path) {try FileManager.default.removeItem(at:url)}
            return
        }
        guard session.origin=="http://127.0.0.1:42773" else {throw CarryIssue.invalidOrigin}
        let sealed=try AES.GCM.seal(JSONEncoder().encode(session),using:key)
        try XCTUnwrap(sealed.combined).write(to:url,options:[.atomic,.completeFileProtection])
    }
}

// Interrupt only the protected marker write. Reading the saved session
// still uses this run's own encrypted vault and all files remain in place.
private struct InterruptedEntry:SessionVault {
    let vault:TestSessionStore
    let marker:URL
    func session()throws ->Session? {
        let value=try vault.session()
        try FileManager.default.createDirectory(at:marker,withIntermediateDirectories:false)
        return value
    }
    func replace(with session:Session?)throws {throw CarryIssue.unconfirmed}
}

final class OfflineSessionTests:XCTestCase {
    let original="A river bends around the west bank."
    let edit="A river bends around the west bank. Measured at noon."

    @MainActor func testRunOfflineStage() async throws {
        continueAfterFailure=false
        let env=ProcessInfo.processInfo.environment
        let key=try XCTUnwrap(env["CARRY_TRIP_ID"].flatMap(UUID.init(uuidString:)))
        let stage=try XCTUnwrap(env["CARRY_TRIP_STAGE"])
        let seed=try XCTUnwrap(Data(base64Encoded:env["CARRY_TRIP_VAULT"] ?? ""))
        XCTAssertEqual(seed.count,32)
        let root=FileManager.default.temporaryDirectory.appending(path:"carry-trip-"+key.uuidString)
        XCTAssertEqual(Service.defaultOrigin,"http://127.0.0.1:42773")
        if stage=="clear" {
            if FileManager.default.fileExists(atPath:root.path) {try FileManager.default.removeItem(at:root)}
            return
        }
        let files=DeviceStore(directory:root)
        if ["storageCreate","quoteCreate","quoteChange","alertStart","shortQuestion","shortReview","timerReceiver","timerOffer","calendarStart","windowStart","windowPhone","removalCreate","removalDisconnect","prepare","uploadInterrupted","uploadClose","uploadHold","uploadOther","familiesStart","familiesView","switchbookStart","switchbookView","mappingCreate","mappingChange","paperStart","paperView","officeStart","officeGuest","practiceStart","practiceView","lectureStart","lectureView","catchupStart","catchupRemove","evidenceStart","evidenceChange"].contains(stage) {try files.remember(.local)}
        let vault=TestSessionStore(url:root.appending(path:"recovery"),key:SymmetricKey(data:seed))
        if stage=="interruptEntry" || stage=="secondExit" {
            let suite="carry-entry-"+key.uuidString
            let prefs=try XCTUnwrap(UserDefaults(suiteName:suite))
            defer {prefs.removePersistentDomain(forName:suite)}
            prefs.set(true,forKey:"CarryInstalled")
            let saved=try XCTUnwrap(vault.session())
            let marker=root.appending(path:"entry.json")
            if stage=="interruptEntry" {
                XCTAssertEqual(try files.entry(),.account)
                let before=try files.read(saved)
                XCTAssertNotNil(before.local?.pending)
                XCTAssertEqual(before.alertJournal.queue.count,1)
                let path=root.appending(path:saved.fileKey+".json")
                let bytes=try Data(contentsOf:path)
                // Recreate the preference-only installation in this throwaway run.
                try FileManager.default.removeItem(at:marker)
                let fault=InterruptedEntry(vault:vault,marker:marker)
                XCTAssertThrowsError(try files.openingEntry(vault:fault,legacy:prefs))
                XCTAssertThrowsError(try files.entry())
                XCTAssertEqual(try vault.session(),saved)
                XCTAssertTrue(try Data(contentsOf:path)==bytes)
                XCTAssertEqual(try files.read(saved).local?.pending,before.local?.pending)
                XCTAssertTrue(try FileManager.default.contentsOfDirectory(atPath:marker.path).isEmpty)
                try FileManager.default.removeItem(at:marker)
                XCTAssertNil(try files.entry())
                return
            }
            XCTAssertNil(try files.entry())
            XCTAssertEqual(try files.openingEntry(vault:vault,legacy:prefs),.account)
            XCTAssertEqual(try files.entry(),.account)
        }
        let desk=Desk(files:files,vault:vault)
        XCTAssertEqual(desk.label,env["CARRY_RECOVERY_LABEL"])
        if stage.hasPrefix("removal") {try await runRemovalStage(desk,stage,vault:vault);return}
        XCTAssertFalse(desk.locked)
        if stage=="alertStart" {
            desk.edit(title:"Field study",text:"Survey the west bank.")
            desk.signIn()
            try await idle(desk)
            XCTAssertNotNil(desk.entrance)
            XCTAssertNil(desk.session)
            XCTAssertNil(try vault.session())
            await desk.confirmEntrance(copy:true)
            XCTAssertEqual(desk.account?.identity,"development")
            try await setPhoneNotificationRoutes(desk,files:files)
            XCTAssertEqual(desk.session,try vault.session())
            return
        }
        if stage=="alertReturn" {
            XCTAssertNotNil(desk.session)
            XCTAssertEqual(desk.session,try vault.session())
            XCTAssertEqual(desk.book.alerts.schedules.first?.version,1)
            await desk.refresh()
            _=try checkRevisedWake(desk,restored:true)
            XCTAssertEqual(try files.read(desk.session).alerts.schedules.first?.version,3)
            return
        }
        if stage.hasPrefix("short") {try await runAnswerStage(desk,stage);return}
        if stage.hasPrefix("timer") {try await runTimerStage(desk,stage);return}
        if stage=="calendarStart" {try await adjustCalendar(desk,vault:vault);return}
        if stage=="calendarReturn" {try await reviewOriginalTime(desk,vault:vault);return}
        if stage.hasPrefix("window") {try await runWindowStage(desk,stage,vault:vault);return}
        if stage.hasPrefix("storage") {try await runStorageStage(desk,stage);return}
        if stage.hasPrefix("quote") {try await runQuoteStage(desk,stage);return}
        if stage.hasPrefix("evidence") {try await runEvidenceStage(desk,stage);return}
        if stage.hasPrefix("catchup") {try await runCatchupStage(desk,stage);return}
        if stage.hasPrefix("lecture") {try await runLectureStage(desk,stage);return}
        if stage.hasPrefix("practice") {try await runPracticeStage(desk,stage);return}
        if stage.hasPrefix("office") {try await runOfficeStage(desk,stage);return}
        if stage.hasPrefix("paper") {try await runPaperStage(desk,stage);return}
        if stage.hasPrefix("mapping") {try await reviewSource(desk,stage:stage);return}
        if stage.hasPrefix("switchbook") {try await runSwitchbookStage(desk,stage);return}
        if stage.hasPrefix("families") {try await runFamiliesStage(desk,stage);return}
        if stage.hasPrefix("upload") {try await runUploadStage(desk,stage);return}
        if stage=="prepare" {
            desk.edit(title:"Fieldwork "+desk.label,text:original)
            desk.signIn()
            try await idle(desk)
            XCTAssertNotNil(desk.entrance)
            await desk.confirmEntrance(copy:true)
            XCTAssertNotNil(desk.session)
            XCTAssertTrue(desk.book.offlinePacks.isEmpty)
            if desk.label=="iPad" {
                let other=try XCTUnwrap(desk.account?.library?.packs?.first)
                XCTAssertNotEqual(other.device,desk.account?.device)
                XCTAssertEqual(other.state,.ready)
            }
            await desk.save()
            let note=try XCTUnwrap(desk.book.current)
            let account=try XCTUnwrap(desk.account)
            let exercise=try XCTUnwrap(ShortItem(account:account,note:note,block:try XCTUnwrap(note.textBlock()?.id),
                            format:.exercise,prompt:"Which bank?",seconds:60,expected:"West",rule:.exact))
            XCTAssertTrue(desk.changeBook{$0.spare.items.append(exercise)})
            let pdf=UIGraphicsPDFRenderer(bounds:CGRect(x:0,y:0,width:560,height:700)).pdfData { ctx in
                ctx.beginPage()
                ("Survey" as NSString).draw(at:CGPoint(x:65,y:52),withAttributes:nil)
                ctx.beginPage()
                ("Map" as NSString).draw(at:CGPoint(x:65,y:52),withAttributes:nil)
            }
            let text=Data(String(repeating:"Observe the bank.\n",count:24000).utf8)
            let choices=[PickedSource(name:"Readings.txt",bytes:text),PickedSource(name:"Maps.pdf",bytes:pdf)]
            var required=Set<String>()
            for source in choices {
                let call=source.call(owner:account.owner,space:note.space,previous:nil,encoding:"auto")
                let reply=await desk.projectCall(call)
                XCTAssertEqual(reply?.receipt?.file,call.file)
                required.insert(call.file)
            }
            let task=AgendaValue(kind:.task,title:"Review "+desk.label,start:AgendaStamp(Date(),zone:.gmt),note:note.id)
            XCTAssertTrue(desk.scheduleEntries([.set(task,space:note.space)]))
            try await idle(desk)
            await desk.refresh()
            try await idle(desk)
            XCTAssertTrue(desk.book.agenda.queue.isEmpty)
            let small=PackProposal(note,options:PackOptions(goal:"Read note",wifiOnly:false),book:desk.book)
            await desk.preparePack(small)
            let prior=try XCTUnwrap(desk.book.offlinePacks.first)
            XCTAssertEqual(desk.packState(prior),.ready)
            let plan=PackProposal(note,options:PackOptions(goal:"Answer the question",wifiOnly:false,include:required,exercise:exercise.id),book:desk.book)
            XCTAssertTrue(plan.fits)
            XCTAssertEqual(plan.items.count,2)
            await desk.preparePack(plan)
            let broken=try XCTUnwrap(desk.book.offlinePacks.first)
            XCTAssertEqual(broken.state,.paused)
            XCTAssertEqual(desk.packState(prior),.ready)
            let reading=try XCTUnwrap(broken.entries.first{$0.meta.kind=="text"})
            XCTAssertEqual(broken.progress[reading.key]?.offset,PackBudget.chunk*2)
            XCTAssertGreaterThan(broken.spent,PackBudget.chunk*2)
            return
        }
        XCTAssertNotNil(try vault.session())
        let pack=try XCTUnwrap(desk.book.offlinePacks.first)
        let disk=try XCTUnwrap(desk.packFiles)
        XCTAssertNotEqual(desk.packState(pack),.ready)
        if stage=="recover" {
            await desk.checkPacks()
            await desk.resumePack(pack.id)
            let ready=try XCTUnwrap(desk.book.pack(pack.id))
            XCTAssertEqual(desk.packState(ready),.ready)
            XCTAssertEqual(ready.reported,ready.sequence)
            XCTAssertEqual(ready.downloaded,ready.entries.reduce(0){$0+$1.meta.bytes})
            XCTAssertTrue(ready.entries.allSatisfy{ready.progress[$0.key]?.opened != nil})
            XCTAssertGreaterThan(ready.spent,ready.downloaded)
            XCTAssertGreaterThan(ready.remaining,0)
            return
        }
        let reading=try XCTUnwrap(pack.entries.first{$0.meta.kind=="pdf"})
        if stage=="repairReading" {
            // Only the invented copy in this run's temporary vault.
            let scope=root.standardizedFileURL.path+"/"
            let url=disk.original(reading)
            guard url.standardizedFileURL.path.hasPrefix(scope),reading.meta.name=="Maps.pdf",
                  pack.state == .ready,pack.device==desk.account?.device,
                  let space=desk.account?.spaces.first(where:{$0.id==pack.space}) else {return XCTFail("Expected scoped fixture")}
            let original=try disk.read(reading)
            let earlier=try XCTUnwrap(desk.book.offlinePacks.first{$0.id != pack.id})
            XCTAssertTrue(desk.changeBook{$0.add(space:space,title:"Unsent field notes",text:"Keep the depth marks")})
            let unsent=try XCTUnwrap(desk.book.local?.id)
            desk.openPackNote(pack)
            XCTAssertEqual(desk.book.selected,pack.note)
            try Data("damaged test copy".utf8).write(to:url,options:.atomic)
            await desk.checkPacks()
            let broken=try XCTUnwrap(desk.book.pack(pack.id))
            XCTAssertEqual(desk.packState(broken),.incomplete)
            XCTAssertEqual(broken.failedReadings,[reading])
            XCTAssertEqual(broken.progress[reading.key]?.issue,.corrupt)
            XCTAssertEqual(broken.progress[reading.key]?.offset,0)
            XCTAssertNil(broken.progress[reading.key]?.opened)
            XCTAssertEqual(broken.remainingEstimate,PackBudget.cost(original.count)+PackBudget.overhead)
            XCTAssertEqual(desk.packState(try XCTUnwrap(desk.book.pack(earlier.id))),.ready)
            let plan=AlertPlan(desk.book)
            let problem=try XCTUnwrap(plan.events.first{$0.ref.id==pack.id && $0.ref.index==1})
            XCTAssertTrue(problem.needed)
            XCTAssertEqual(problem.family,.offline)
            XCTAssertTrue(problem.due(plan.now))
            XCTAssertFalse(AlertBatch(members:[problem],time:problem.when,held:false).notificationBody(plan.prefs).contains("Maps"))
            desk.openAlert(problem)
            try await idle(desk)
            XCTAssertEqual(desk.panel,.lastBar)
            XCTAssertEqual(desk.packSelection,pack.id)
            XCTAssertTrue(desk.book.alerts.marks.contains{$0.id==problem.id && $0.read})
            await desk.resumePack(pack.id)
            let recovered=try XCTUnwrap(desk.book.pack(pack.id))
            XCTAssertEqual(desk.packState(recovered),.ready)
            XCTAssertEqual(recovered.downloaded-pack.downloaded,original.count)
            XCTAssertGreaterThan(recovered.spent,pack.spent)
            XCTAssertTrue(recovered.failedReadings.isEmpty)
            XCTAssertEqual(recovered.reported,recovered.sequence)
            XCTAssertEqual(try disk.read(reading),original)
            XCTAssertFalse(AlertPlan(desk.book).events.contains{$0.id==problem.id})
            XCTAssertEqual(try files.read(try XCTUnwrap(desk.session)).draft(unsent)?.write.text,"Keep the depth marks")
            XCTAssertEqual(desk.book.note(pack.note)?.revision,pack.revision)
            return
        }
        let source=StudySource(reading.meta)
        if stage=="offline" || stage=="secondExit" {
            await desk.refresh(quiet:true)
            XCTAssertTrue(desk.offline)
            await desk.checkPacks()
            XCTAssertEqual(desk.packState(try XCTUnwrap(desk.book.pack(pack.id))),.ready)
            XCTAssertTrue(AlertPlan(desk.book).events.contains{$0.family == .offline && $0.ref.id==pack.id})
        }
        if stage=="offline" {
            let document=try StudyDocument(data:disk.read(reading),source:source)
            XCTAssertEqual(document.pdf.pageCount,2)
            let page=try XCTUnwrap(document.page(1))
            desk.openPackNote(pack)
            desk.showSource(source)
            var pane=desk.book.studyPane
            pane.move(1);desk.setStudy(pane)
            var mark=page.blank()
            let points=[CGPoint(x:50,y:65),CGPoint(x:70,y:69),CGPoint(x:90,y:73),CGPoint(x:110,y:77)]
            let samples=points.enumerated().map { i,point in
                PKStrokePoint(location:point,timeOffset:Double(i)*0.03,size:CGSize(width:4,height:4),
                              opacity:1,force:0.5,azimuth:0,altitude:1)
            }
            let stroke=PKStroke(ink:PKInk(.pen,color:.black),path:PKStrokePath(controlPoints:samples,creationDate:Date()))
            mark.ink=PKDrawing(strokes:[stroke]).dataRepresentation()
            desk.saveStudy(mark,source:source,index:1)
            desk.runExercise(pack)
            let exercise=try XCTUnwrap(pack.exercise)
            let shortSession=try XCTUnwrap(desk.book.spare.active?.id)
            XCTAssertTrue(desk.editShortWork(exercise.id,session:shortSession){$0.response="West";$0.revealAnswer()})
            XCTAssertEqual(desk.book.spare.active?.turns.first?.item.expected,"West")
            XCTAssertEqual(desk.book.spare.active?.turns.first?.checkedAnswer?.matched,true)
            XCTAssertEqual(desk.book.spare.active?.packID,pack.id)
            XCTAssertTrue(desk.changeBook{$0.spare.runs[0].complete(.recalled)})
            let audio=try silence(at:root)
            _=try desk.inboxFiles.keep(.init(name:"Example.wav",bytes:audio),origin:"picked")
            let series=try XCTUnwrap(desk.book.events.first{$0.segments.first?.value.note==pack.note})
            let task=try XCTUnwrap(series.occurrence(0,in:.gmt))
            XCTAssertTrue(desk.focusControl(.init(kind:.start,program:task.focusProgram)))
            try await idle(desk)
            desk.edit(text:edit)
            await desk.save()
            XCTAssertNotNil(desk.book.draft(pack.note)?.pending)
            let tomorrow=try XCTUnwrap(Calendar.civil.move(Calendar.civil.dayKey(Date()),by:1))
            let reminder=AlertSpec(kind:.reminder,title:"Pack review",day:tomorrow,zone:"UTC",
                                   devices:[desk.book.focusDevice])
            XCTAssertTrue(desk.changeBook {try $0.changeAlerts(.init(kind:.schedule,base:0,id:newID(),spec:reminder,future:false))})
            XCTAssertEqual(desk.book.alertJournal.queue.count,1)
            XCTAssertTrue(desk.stored)
            return
        }
        if stage=="secondExit" {
            let queued=try XCTUnwrap(desk.book.alertJournal.queue.first)
            XCTAssertEqual(queued.call.command.spec?.devices,[desk.book.focusDevice])
            XCTAssertEqual(queued.call.command.spec?.title,"Pack review")
            XCTAssertEqual(desk.book.text,edit)
            let ink=try XCTUnwrap(desk.book.study?.marks[source.id]?[1]?.ink)
            XCTAssertEqual(try PKDrawing(data:ink).strokes.count,1)
            let turn=try XCTUnwrap(desk.book.spare.runs.first?.turns.first)
            XCTAssertEqual(turn.response,"West")
            XCTAssertEqual(turn.result,.recalled)
            XCTAssertEqual(turn.checkedAnswer?.rule,.exact)
            XCTAssertEqual(turn.checkedAnswer?.matched,true)
            XCTAssertEqual(desk.book.lastExercise(in:pack),turn)
            XCTAssertTrue(desk.book.spare.pending.isEmpty)
            let item=try XCTUnwrap(desk.inboxFiles.drafts().first)
            let player=try AVAudioPlayer(data:desk.inboxFiles.read(item))
            XCTAssertGreaterThan(player.duration,0)
            XCTAssertTrue(desk.book.clips.isEmpty)
            XCTAssertNotNil(desk.book.timer)
            XCTAssertTrue(desk.focusControl(.init(kind:.finish,progress:"Read map",next:"Plot data")))
            try await idle(desk)
            XCTAssertNil(desk.book.timer)
            XCTAssertEqual(desk.book.focus.waiting.count,2)
            XCTAssertNotNil(desk.book.draft(pack.note)?.pending)
            return
        }
        if stage=="return" {
            XCTAssertEqual(desk.book.focusHistory.first?.next,"Plot data")
            XCTAssertEqual(desk.book.text,edit)
            let task=try XCTUnwrap(desk.book.draft(pack.note)?.pending)
            let alert=try XCTUnwrap(desk.book.alertJournal.queue.first?.call.command)
            await desk.refresh()
            try await idle(desk)
            await desk.refresh()
            XCTAssertTrue(desk.book.focus.waiting.isEmpty)
            XCTAssertTrue(desk.book.alertJournal.queue.isEmpty)
            let assigned=desk.book.alerts.schedules.filter{$0.id==alert.id}
            XCTAssertEqual(assigned.count,1)
            XCTAssertEqual(assigned.first?.segments.first,alert.spec)
            XCTAssertNil(desk.book.draft(task.note)?.pending)
            XCTAssertEqual(desk.book.note(task.note)?.revision,2)
            XCTAssertEqual(desk.book.note(task.note)?.textBlock()?.text,edit)
            XCTAssertTrue(desk.book.clips.isEmpty)
            XCTAssertEqual(try desk.inboxFiles.drafts().count,1)
            XCTAssertEqual(desk.packState(pack),.outdated)
            XCTAssertTrue(desk.stored)
            return
        }
        XCTFail("Unknown offline stage")
    }

    @MainActor private func runRemovalStage(_ desk:Desk,_ stage:String,vault:TestSessionStore) async throws {
        let files=desk.files
        switch stage {
        case "removalCreate":
            desk.edit(title:"River",text:original)
            desk.signIn()
            try await idle(desk)
            XCTAssertNotNil(desk.entrance)
            await desk.confirmEntrance(copy:true)
            await desk.save()
            XCTAssertEqual(desk.book.current?.revision,1)
            XCTAssertEqual(desk.account?.notes.count,1)
        case "removalDisconnect":
            desk.signIn()
            try await idle(desk)
            XCTAssertEqual(desk.book.text,original)
            desk.edit(text:edit)
            let session=try XCTUnwrap(desk.session)
            XCTAssertEqual(try files.read(session).text,edit)
            let pack=PackFiles(session,root:files.directory)
            try pack.prepare()
            try Data("sample".utf8).write(to:pack.folder.appending(path:"handout.source"))
            try files.atWindow(UUID()).write(desk.book,session:session)
            try desk.lectureInbox.prepare()
        case "removalDelete":
            let session=try XCTUnwrap(desk.session)
            let cancelled=try await desk.beginRemoval()
            XCTAssertEqual(cancelled.details.usage.notes,1)
            XCTAssertNotEqual(cancelled.verified,session)
            await desk.cancelRemoval(cancelled)
            let keep=try await desk.accountDetails()
            XCTAssertEqual(keep.usage.notes,1)
            XCTAssertEqual(keep.devices.count,2)
            XCTAssertTrue(try files.removals().isEmpty)
            XCTAssertEqual(try vault.session(),session)
            XCTAssertEqual(try files.read(session).text,original)
            let stale=try await desk.beginRemoval()
            var value=AccountPreferences.device(name:"River")
            value.weekStarts="Monday"
            try await desk.saveRegion(value,owner:session.owner,version:0)
            do {
                _=try await desk.deleteReviewedAccount(stale,includingOwnedProjects:true)
                XCTFail("An older review deleted newer data.")
            } catch RemovalIssue.review {}
            XCTAssertEqual(desk.session,session)
            XCTAssertTrue(try files.removals().isEmpty)
            let next=try await desk.beginRemoval()
            let secondWindow=Desk(files:files.atWindow(UUID()),vault:vault)
            XCTAssertEqual(secondWindow.session,session)
            desk.edit(text:edit)
            let ticket=try await desk.deleteReviewedAccount(next,includingOwnedProjects:true)
            XCTAssertTrue(ticket.cleared)
            XCTAssertEqual(ticket.reference,next.reference)
            XCTAssertEqual(ticket.receipt?.backupReview,true)
            XCTAssertEqual(ticket.receipt?.steps?.first(where:{$0.part=="workspace"})?.state,"removed")
            XCTAssertTrue(desk.locked)
            XCTAssertTrue(secondWindow.locked)
            XCTAssertNil(desk.session)
            XCTAssertNil(try vault.session())
            XCTAssertNil(desk.account)
            XCTAssertNil(secondWindow.account)
            XCTAssertEqual(try files.read(nil).text,original)
            XCTAssertNil(try files.read(session).account)
            XCTAssertTrue(try files.otherWindows(session).isEmpty)
            XCTAssertEqual(try files.removals(),[ticket])
        case "removalReceipt":
            XCTAssertTrue(desk.locked)
            XCTAssertNil(try vault.session())
            let ticket=try XCTUnwrap(desk.removalTickets.first)
            let result=try await desk.checkRemoval(ticket)
            XCTAssertEqual(result,ticket)
            desk.openLocal()
            XCTAssertEqual(desk.book.text,original)
            let before=try files.removals()
            let reference=try XCTUnwrap(DeletionReference(ticket.reference ?? ""))
            let status=try await reference.read()
            XCTAssertEqual(status,ticket.receipt)
            XCTAssertEqual(desk.book.text,original)
            XCTAssertEqual(try files.removals(),before)
            XCTAssertNil(try vault.session())
            XCTAssertNil(desk.session)
        case "removalReturn":
            XCTAssertFalse(desk.locked)
            XCTAssertEqual(desk.book.text,edit)
            let session=try XCTUnwrap(desk.session)
            let pack=PackFiles(session,root:files.directory).folder
            let inbox=desk.lectureInbox.folder
            XCTAssertTrue(FileManager.default.fileExists(atPath:pack.path))
            XCTAssertTrue(FileManager.default.fileExists(atPath:inbox.path))
            await desk.refresh()
            XCTAssertTrue(desk.locked)
            XCTAssertNil(desk.session)
            XCTAssertNil(desk.account)
            let until=Date().addingTimeInterval(6)
            while !(try files.removals()).isEmpty && Date()<until {try await Task.sleep(for:.milliseconds(25))}
            XCTAssertNil(try files.read(session).account)
            XCTAssertNil(try vault.session())
            XCTAssertTrue(try files.otherWindows(session).isEmpty)
            XCTAssertTrue(try files.removals().isEmpty)
            XCTAssertFalse(FileManager.default.fileExists(atPath:pack.path))
            XCTAssertFalse(FileManager.default.fileExists(atPath:inbox.path))
            XCTAssertFalse(desk.hasUnsavedAccountChanges)
            XCTAssertTrue(Desk(files:files,vault:vault).locked)
        default:XCTFail("Unknown account removal stage")
        }
    }

    @MainActor func idle(_ desk:Desk) async throws {
        let end=Date().addingTimeInterval(10)
        try await Task.sleep(for:.milliseconds(100))
        while desk.busy && Date()<end {try await Task.sleep(for:.milliseconds(30))}
        XCTAssertFalse(desk.busy)
    }
    private func silence(at root:URL)throws->Data {
        let target=root.appending(path:"silence.wav")
        let format=try XCTUnwrap(AVAudioFormat(standardFormatWithSampleRate:16000,channels:1))
        let buffer=try XCTUnwrap(AVAudioPCMBuffer(pcmFormat:format,frameCapacity:4000))
        buffer.frameLength=4000
        buffer.floatChannelData?[0].initialize(repeating:0,count:4000)
        do {
            let stream=try AVAudioFile(forWriting:target,settings:format.settings)
            try stream.write(from:buffer)
        }
        defer {try? FileManager.default.removeItem(at:target)}
        return try Data(contentsOf:target)
    }
}

extension OfflineSessionTests {
    @MainActor private func runUploadStage(_ desk:Desk,_ stage:String) async throws {
        if ["uploadInterrupted","uploadClose","uploadHold","uploadOther"].contains(stage) {
            desk.signIn()
            try await idle(desk)
            XCTAssertNotNil(desk.session)
            XCTAssertTrue(desk.book.clips.isEmpty)
        }
        XCTAssertNotNil(desk.session)
        let account=try XCTUnwrap(desk.account)
        let body=Data(String(repeating:"Observe the bank.\n",count:24_000).utf8)
        XCTAssertEqual(body.count,432_000)
        let original=CaptureBody.Original(name:"Observations.txt",bytes:body.count,data:body,sha256:body.sha256)
        if stage=="uploadHold" {
            let space=newID()
            let saved=await desk.projectCall(Call(action:"space",owner:account.owner,operation:newID(),space:space,title:"Stream"))
            XCTAssertNotNil(saved?.receipt)
            let capture=QueuedClip(account:account,title:"Channel survey",origin:"picked",
                 body:CaptureBody(kind:"file",text:"",original:original),space:space)
            XCTAssertTrue(desk.queueClip(capture))
            await desk.refresh()
            let details=try await desk.accountDetails()
            let row=try XCTUnwrap(details.limits?.reservations?.first)
            XCTAssertEqual(row.transfer,capture.call.operation)
            XCTAssertEqual(row.received,PackBudget.chunk)
            XCTAssertEqual(row.size,body.count)
            XCTAssertEqual(row.clip,capture.id)
            return
        }
        if stage=="uploadOther" {
            let details=try await desk.accountDetails()
            XCTAssertEqual(details.limits?.uploads,1)
            XCTAssertEqual(details.limits?.reservations,[])
            XCTAssertNotNil(details.limits?.nextOtherExpiry)
            XCTAssertTrue(desk.book.clips.isEmpty)
            return
        }
        if stage=="uploadRelease" {
            let details=try await desk.accountDetails()
            let row=try XCTUnwrap(details.limits?.reservations?.first)
            let session=try XCTUnwrap(desk.session)
            do {
                try await desk.releaseUpload(row,owner:account.owner,device:newID())
                XCTFail("An unrelated device could release this reservation.")
            } catch CarryIssue.wrongAccount {}
            XCTAssertNil(desk.book.clips.first?.problem)
            let sibling=desk.files.atWindow(UUID())
            try sibling.write(desk.book,session:session)
            do {
                try await desk.releaseUpload(row,owner:account.owner,device:account.device)
                XCTFail("Another window still holds this upload.")
            } catch UploadReleaseIssue.otherWindow {}
            var cleared=desk.book
            cleared.localCaptures=[]
            cleared.ledger.entries.removeValue(forKey:row.transfer)
            try sibling.write(cleared,session:session)
            try await desk.releaseUpload(row,owner:account.owner,device:account.device)
            XCTAssertEqual(desk.book.clips.first?.call.command?.body?.original?.data,body)
            XCTAssertNotNil(desk.book.clips.first?.problem)
            XCTAssertEqual(desk.book.ledger.entries[row.id]?.offset,0)
            XCTAssertTrue(desk.book.eligibleClips.isEmpty)
            let updated=try await desk.accountDetails()
            XCTAssertEqual(updated.limits?.uploads,0)
            XCTAssertEqual(updated.limits?.storage.first{$0.kind=="uploads"}?.used,0)
            return
        }
        if stage=="uploadSendAgain" {
            let current=try XCTUnwrap(desk.book.clips.first)
            XCTAssertNotNil(current.problem)
            XCTAssertEqual(current.call.command?.body?.original?.data,body)
            await desk.refresh()
            let paused=try await desk.accountDetails()
            XCTAssertEqual(paused.limits?.uploads,0)
            XCTAssertTrue(desk.book.eligibleClips.isEmpty)
            await desk.sendClip(current)
            XCTAssertTrue(desk.book.clips.isEmpty)
            XCTAssertEqual(desk.book.ledger.entries[current.call.operation ?? ""]?.confirmed?.clip,current.id)
            return
        }
        if stage=="uploadArrived" {
            await desk.refresh()
            let details=try await desk.accountDetails()
            XCTAssertEqual(details.limits?.uploads,0)
            XCTAssertNil(details.limits?.nextOtherExpiry)
            XCTAssertEqual(desk.account?.notes.filter{$0.title=="Channel survey" && $0.revision==1}.count,1)
            XCTAssertEqual(desk.account?.library?.captures?.count,1)
            XCTAssertEqual(desk.account?.library?.files?.first?.digest,body.sha256)
            return
        }
        if stage=="uploadInterrupted" {
            for name in ["Upload","Retired","Independent"] {
                let call=Call(action:"space",owner:account.owner,operation:newID(),space:newID(),title:name)
                let saved=await desk.projectCall(call)
                XCTAssertNotNil(saved?.receipt)
            }
            for name in ["Upload","Retired"] {
                let space=try XCTUnwrap(desk.account?.spaces.first{$0.title==name})
                let capture=QueuedClip(account:account,title:name+" file",origin:"picked",
                    body:CaptureBody(kind:"file",text:"",original:original),space:space.id)
                XCTAssertTrue(desk.queueClip(capture))
            }
            await desk.refresh()
            let changes=desk.book.activeChanges.filter{$0.kind=="Capture"}
            XCTAssertEqual(changes.count,2)
            for entry in changes {
                XCTAssertEqual(entry.offset,PackBudget.chunk)
                XCTAssertEqual(entry.total,432_000)
                XCTAssertGreaterThan(entry.uploadBytes,entry.offset)
                XCTAssertNotNil(entry.retry)
                XCTAssertFalse(entry.held)
            }
            XCTAssertFalse(AlertPlan(desk.book).events.contains{$0.family == .sync && $0.ref.origin == .local})
            let space=try XCTUnwrap(desk.account?.spaces.first{$0.title=="Independent"})
            desk.new(in:space);desk.edit(title:"Independent edit",text:"One observation")
            XCTAssertTrue(desk.changeBook{book in XCTAssertNotNil(book.queue())})
            XCTAssertEqual(desk.book.activeChanges.filter{$0.kind=="Note"}.count,1)
            return
        }
        if stage=="uploadClose" {
            let space=try XCTUnwrap(account.spaces.first{$0.title=="Retired"})
            let check=await desk.projectCall(Call(action:"inventory",owner:account.owner,space:space.id,purpose:"archive"))
            let plan=try XCTUnwrap(check?.inventory)
            let close=await desk.organize(space.id,["kind":.string("archive"),"proof":.string(plan.proof)],cursor:plan.cursor)
            XCTAssertNotNil(close?.receipt)
            XCTAssertFalse(desk.account?.spaces.contains{$0.id==space.id} ?? true)
            return
        }
        if stage=="uploadResume" {
            XCTAssertEqual(desk.book.clips.count,2)
            await desk.refresh()
            XCTAssertEqual(desk.book.clips.count,2)
            let lost=try XCTUnwrap(desk.book.clips.first{$0.title=="Upload file"})
            let entry=try XCTUnwrap(desk.book.delivery(lost))
            XCTAssertEqual(entry.offset,entry.total)
            XCTAssertNil(entry.confirmed)
            XCTAssertNotNil(entry.retry)
            let closed=try XCTUnwrap(desk.book.clips.first{$0.title=="Retired file"})
            XCTAssertNotNil(closed.problem)
            XCTAssertTrue(try XCTUnwrap(desk.book.delivery(closed)).held)
            let held=AlertPlan(desk.book).events.filter{$0.family == .sync && $0.ref.origin == .local}
            XCTAssertEqual(held.count,1)
            XCTAssertEqual(held.first?.ref.id,closed.id)
            XCTAssertTrue(try XCTUnwrap(held.first).privateEvent)
            XCTAssertFalse(desk.book.captureDestinationAvailable(closed))
            XCTAssertEqual(desk.account?.notes.filter{$0.title=="Independent edit"}.count,1)
            XCTAssertFalse(desk.book.activeChanges.contains{$0.kind=="Note"})
            return
        }
        XCTAssertTrue(["uploadRetry","uploadCheck"].contains(stage))
        await desk.refresh()
        if stage=="uploadRetry" {
            XCTAssertEqual(desk.book.clips.count,1)
            let retained=try XCTUnwrap(desk.book.clips.first)
            XCTAssertEqual(retained.title,"Retired file")
            XCTAssertEqual(retained.call.command?.body?.original?.data,body)
            XCTAssertNotNil(retained.problem)
            let held=AlertPlan(desk.book).events.filter{$0.family == .sync && $0.ref.origin == .local}
            XCTAssertEqual(held.count,1)
            let intervention=try XCTUnwrap(held.first)
            desk.openAlert(intervention)
            try await idle(desk)
            XCTAssertEqual(desk.panel,.sync)
            XCTAssertEqual(desk.syncNotice,intervention.ref)
            XCTAssertEqual(desk.book.captureForNotice(intervention.ref)?.id,retained.id)
            XCTAssertEqual(desk.book.alerts.marks.first{$0.id==intervention.id}?.read,true)
            let before=try XCTUnwrap(desk.book.delivery(retained))
            await desk.sendClip(retained)
            XCTAssertEqual(desk.book.delivery(retained)?.attempts,before.attempts)
            XCTAssertEqual(desk.book.delivery(retained)?.offset,before.offset)
            XCTAssertEqual(desk.book.clips.first?.call.command?.body?.original?.data,body)
            desk.panel=nil
            XCTAssertNil(desk.syncNotice)
            let accepted=desk.book.ledger.entries.values.filter{$0.kind=="Capture" && $0.confirmed != nil}
            XCTAssertEqual(accepted.count,1)
            let entry=try XCTUnwrap(accepted.first)
            XCTAssertGreaterThan(entry.uploadBytes,432_000)
            XCTAssertEqual(entry.attempts,3)
            XCTAssertNotNil(entry.confirmed?.file)
            XCTAssertNotNil(desk.book.ledger.lastAccepted)
            XCTAssertTrue(desk.stored)
        } else {XCTAssertTrue(desk.book.clips.isEmpty)}
        let saved=try XCTUnwrap(desk.account)
        XCTAssertEqual(saved.notes.filter{$0.title=="Independent edit" && $0.revision==1}.count,1)
        XCTAssertEqual(saved.notes.filter{$0.title=="Upload file" && $0.revision==1}.count,1)
        XCTAssertEqual(saved.library?.captures?.count,1)
        let source=try XCTUnwrap(saved.library?.files?.first)
        XCTAssertEqual(source.bytes,body.count)
        XCTAssertEqual(source.digest,body.sha256)
        XCTAssertEqual(saved.library?.files?.count,1)
        XCTAssertFalse(saved.notes.contains{$0.title=="Retired file"})
    }
}

extension OfflineSessionTests {
    @MainActor private func runEvidenceStage(_ desk:Desk,_ stage:String) async throws {
        let sentence="We received 40 responses."
        if stage=="evidenceStart" {
            desk.edit(title:"Wetland survey",text:sentence)
            desk.signIn()
            try await idle(desk)
            XCTAssertNotNil(desk.entrance)
            await desk.confirmEntrance(copy:true)
            await desk.save()
            let current=try XCTUnwrap(desk.book.current)
            let space=current.space
            desk.documentChange(current.blocks+[.block("text",text:"River study")],command:"insert")
            await desk.save()
            XCTAssertEqual(desk.book.current?.revision,2)
            let account=try XCTUnwrap(desk.account)
            let sample=try XCTUnwrap(account.library?.boxOptions?.first{$0.sample && $0.account=="field"})
            let connection=BoxCall(action:"box",owner:account.owner,space:space,operation:newID(),command:[
                "kind":.string("connect"),"purpose":.string("Isolated field survey test"),
                "account":.string(sample.account),"exportCopies":.bool(false)])
            let linked=await desk.projectCall(connection)
            XCTAssertNotNil(linked?.receipt)
            XCTAssertTrue(desk.account?.library?.box?.first?.sample==true)
            XCTAssertEqual(desk.account?.library?.files?.first?.revision,"101")
            return
        }
        if stage=="evidenceChange" {
            desk.signIn()
            try await idle(desk)
        }
        XCTAssertNotNil(desk.session)
        let account=try XCTUnwrap(desk.account)
        let note=try XCTUnwrap(account.notes.first{$0.title=="Wetland survey"})
        let sample=try XCTUnwrap(account.library?.box?.first{$0.space==note.space && $0.sample})
        let connection=try XCTUnwrap(sample.id)
        let file=try XCTUnwrap(sample.file)
        desk.select(note.id)
        if stage=="evidenceOffline" {
            let position:SectionBlock=["kind":.string("cell"),"key":.string("Place"),"row":.string("West"),"column":.string("Responses")]
            let source:SectionBlock=["file":.string(file),"revision":.string("101"),"position":.object(position),
                                     "capturedAt":.int(Int(Date().alertMS))]
            let annotation=SectionBlock.block("annotation",text:"West survey")
                .setting("style",.string("citation")).setting("author",.string("Reader")).setting("evidence",.object(source))
            let anchor=try XCTUnwrap(note.blocks[0].anchoring(annotation,selection:Selection(start:12,length:2),revision:2))
            desk.documentChange(note.blocks+[anchor],command:"annotate")
            await desk.save()
            let pending=try XCTUnwrap(desk.book.draft(note.id)?.pending)
            XCTAssertEqual(pending.base,2)
            XCTAssertTrue(desk.book.delivery(pending).references.contains(file+"@101"))
            return
        }
        if stage=="evidenceChange" {
            var sections=note.blocks
            sections[1]=sections[1].replacing("River study at noon")
            desk.documentChange(sections,command:"edit")
            await desk.save()
            XCTAssertEqual(desk.book.current?.revision,3)
            for kind in ["simulate","refresh"] {
                var command:SectionBlock=["kind":.string(kind),"connection":.string(connection)]
                if kind=="simulate" {command["scenario"] = .string("revised")}
                let result=await desk.projectCall(BoxCall(action:"box",owner:account.owner,space:note.space,
                    operation:newID(),command:command))
                XCTAssertNotNil(result?.receipt)
            }
            XCTAssertEqual(desk.account?.library?.files?.first?.revision,"102")
            XCTAssertTrue(desk.decisions.filter{$0.evidence != nil && $0.active}.isEmpty)
            return
        }
        await desk.refresh()
        let current=try XCTUnwrap(desk.book.current)
        XCTAssertTrue(desk.book.activeChanges.filter{$0.kind=="Note"}.isEmpty)
        XCTAssertTrue(desk.account?.reviews.isEmpty==true)
        XCTAssertEqual(current.blocks[1].bodyText,"River study at noon")
        let claim=try XCTUnwrap(desk.account?.library?.claims?.first)
        let notices=AlertPlan(desk.book).events.filter{$0.message?.source=="decision" && $0.family == .sync}
        XCTAssertEqual(notices.count,1)
        let notice=try XCTUnwrap(notices.first)
        if stage=="evidenceResult" {
            XCTAssertEqual(current.revision,5)
            XCTAssertEqual(current.blocks[0].bodyText,"We received 38 responses.")
            XCTAssertEqual(claim.cited,"102")
            XCTAssertEqual(claim.state,"valid")
            XCTAssertNil(claim.decision)
            XCTAssertTrue(notice.ended)
            let resolved=try XCTUnwrap(desk.recordedDecision(notice))
            desk.openAlert(notice)
            XCTAssertEqual(desk.decisionID,resolved.id)
            XCTAssertEqual(desk.decisionFilter,"Results")
            XCTAssertEqual(resolved.revision,5)
            await desk.perform(Call(action:"history",note:note.id))
            let prior=try XCTUnwrap(desk.history.first{$0.revision==4})
            XCTAssertEqual(prior.blocks[0].bodyText,sentence)
            XCTAssertEqual(prior.blocks.last?["evidence"]?.object["revision"]?.string,"101")
            XCTAssertEqual(current.blocks.last?["evidence"]?.object["revision"]?.string,"102")
            return
        }
        XCTAssertEqual(current.revision,4)
        XCTAssertEqual(current.blocks[0].bodyText,sentence)
        XCTAssertEqual(claim.savedBy,"iPhone")
        XCTAssertEqual(claim.documentRevision,4)
        XCTAssertEqual(claim.cited,"101")
        XCTAssertEqual(claim.atSave,"102")
        XCTAssertEqual(claim.before?.value,"40")
        XCTAssertEqual(claim.after?.value,"38")
        XCTAssertEqual(desk.decisions.filter{$0.evidence != nil && $0.active}.count,1)
        let decision=try XCTUnwrap(desk.decisions.first{$0.id==claim.decision})
        XCTAssertEqual(notice.message?.target,decision.id)
        if stage=="evidenceReconnect" {
            let old=await desk.readFile(note.space,file,"101")
            XCTAssertEqual(old?.meta.digest,claim.beforeDigest)
            XCTAssertNotNil(claim.beforeDigest)
            desk.openAlert(notice)
            try await idle(desk)
            XCTAssertEqual(desk.decisionID,decision.id)
            XCTAssertTrue(desk.handleAlerts(.dismiss,refs:[notice.ref]))
            try await idle(desk)
            await desk.refresh()
            XCTAssertTrue(desk.decisions.contains{$0.id==decision.id && $0.active})
            return
        }
        XCTAssertEqual(stage,"evidenceResolve")
        let reference=try XCTUnwrap(claim.refreshed)
        let command:SectionBlock=["kind":.string("edit"),"claim":.string(claim.id),"note":.string(note.id),
            "base":.int(current.revision),"version":.int(decision.version),"decision":.string(decision.id),
            "comparedRevision":.string("102"),"text":.string("38"),"evidence":.object(reference)]
        let call=EvidenceCall(owner:account.owner,space:note.space,command:command)
        let result=await desk.projectCall(call)
        XCTAssertEqual(result?.receipt?.revision,5)
        let repeated=await desk.projectCall(call)
        XCTAssertEqual(repeated?.receipt?.operation,call.operation)
        XCTAssertEqual(repeated?.receipt?.revision,5)
        XCTAssertEqual(desk.book.current?.revision,5)
    }
}

extension OfflineSessionTests {
    @MainActor private func runCatchupStage(_ desk:Desk,_ stage:String) async throws {
        let keep="Retain this contribution",next="Independent change"
        if stage=="catchupStart" {
            desk.edit(title:"Old observation",text:"West")
            desk.signIn()
            try await idle(desk)
            XCTAssertNotNil(desk.entrance)
            await desk.confirmEntrance(copy:true)
            await desk.save()
            let space=try XCTUnwrap(desk.space)
            desk.new(in:space)
            desk.edit(title:"New observation",text:"East")
            await desk.save()
            XCTAssertEqual(desk.account?.notes.count,2)
            return
        }
        if stage=="catchupRemove" {
            desk.signIn()
            try await idle(desk)
        }
        let account=try XCTUnwrap(desk.account)
        let current=try XCTUnwrap(account.notes.first{$0.title=="New observation"})
        switch stage {
        case "catchupQueue":
            let old=try XCTUnwrap(account.notes.first{$0.title=="Old observation"})
            for (id,text) in [(old.id,keep),(current.id,next)] {
                desk.select(id);desk.edit(text:text)
                await desk.save()
                XCTAssertNotNil(desk.book.draft(id)?.pending)
            }
            XCTAssertTrue(desk.stored)
        case "catchupRemove":
            let old=try XCTUnwrap(account.notes.first{$0.title=="Old observation"})
            let check=await desk.projectCall(Call(action:"inventory",owner:account.owner,note:old.id,space:old.space,purpose:"trash"))
            let plan=try XCTUnwrap(check?.inventory)
            let result=await desk.organize(old.space,["kind":.string("trash"),"note":.string(old.id),"proof":.string(plan.proof)],cursor:plan.cursor)
            XCTAssertNotNil(result?.receipt)
            XCTAssertNil(desk.book.note(old.id))
        case "catchupReturn":
            let old=try XCTUnwrap(account.notes.first{$0.title=="Old observation"})
            await desk.refresh()
            XCTAssertNotEqual(desk.account?.cursor.split(separator:".").first,account.cursor.split(separator:".").first)
            XCTAssertGreaterThan(desk.book.ledger.traffic["Full refreshes"]?.total ?? 0,0)
            XCTAssertEqual(desk.account?.notes.count,1)
            XCTAssertNil(desk.book.note(old.id))
            XCTAssertEqual(desk.book.note(current.id)?.textBlock()?.text,next)
            XCTAssertEqual(desk.book.note(current.id)?.revision,2)
            XCTAssertTrue(desk.book.activeChanges.isEmpty)
            XCTAssertEqual(desk.book.drafts.count,1)
            desk.select(old.id)
            XCTAssertTrue(desk.book.needsRecovery)
            XCTAssertEqual(desk.book.text,keep)
            desk.recoverCopy()
            XCTAssertNotEqual(desk.book.selected,old.id)
            XCTAssertEqual(desk.book.local?.write.text,keep)
            XCTAssertEqual(desk.book.local?.write.base,0)
            XCTAssertNil(desk.book.local?.pending)
        case "catchupSnapshot":
            await desk.refresh()
            XCTAssertEqual(desk.book.note(current.id)?.revision,2)
            XCTAssertEqual(desk.account?.notes.count,1)
            XCTAssertTrue(desk.book.drafts.isEmpty)
        case "catchupObserve":
            XCTAssertEqual(current.revision,2)
            let arrived=await desk.waitForChanges()
            XCTAssertTrue(arrived)
            XCTAssertGreaterThan(desk.book.ledger.traffic["Foreground checks"]?.total ?? 0,0)
            await desk.refresh(quiet:true)
            XCTAssertEqual(desk.book.note(current.id)?.revision,3)
            XCTAssertEqual(desk.book.note(current.id)?.textBlock()?.text,"East at noon")
            XCTAssertGreaterThan(desk.book.ledger.traffic["Updates"]?.total ?? 0,0)
            XCTAssertEqual(desk.account?.notes.count,1)
        case "catchupEdit":
            desk.select(current.id)
            desk.edit(text:"East at noon")
            await desk.save()
            XCTAssertEqual(desk.book.current?.revision,3)
            XCTAssertEqual(desk.book.drafts.filter{$0.write.text==keep}.count,2)
            XCTAssertTrue(desk.book.activeChanges.isEmpty)
        default:XCTFail("Unknown catch-up stage")
        }
    }
}

extension OfflineSessionTests {
    @MainActor private func runLectureStage(_ desk:Desk,_ stage:String) async throws {
        let rule="The arithmetic mean is the sum divided by the count."
        if stage=="lectureStart" {
            desk.edit(title:"Statistics",text:rule)
            desk.signIn();try await idle(desk)
            await desk.confirmEntrance(copy:true);await desk.save()
            XCTAssertEqual(desk.book.current?.revision,1)
            return
        }
        if stage=="lectureView" {desk.signIn();try await idle(desk)}
        let n=try XCTUnwrap(desk.book.current),p=try XCTUnwrap(n.textBlock())
        switch stage {
        case "lectureOffline":
            XCTAssertTrue(desk.changeBook{b in
                let first=try b.markMoment(note:n.id,at:15.750,page:4)
                let second=try b.markMoment(note:n.id,at:15.990,page:5)
                XCTAssertNotEqual(first,second)
                let index=try XCTUnwrap(b.school.local.firstIndex{$0.id==first})
                try b.school.local[index].value.select(p.id,text:p.text)
                b.school.local[index].value.time=11_250
                b.school.local[index].value.question="How do I find the mean?"
                try b.queueMoment(b.school.local[index],explain:true)
            })
            await desk.refresh()
            XCTAssertEqual(desk.book.school.pending.count,1)
        case "lectureCold":
            XCTAssertEqual(desk.book.school.local.map{$0.value.time},[15990,11250])
            XCTAssertEqual(desk.book.school.local.last?.value.selected(n),rule)
            XCTAssertEqual(desk.book.school.pending.first?.call.command["value"]?.object["page"],.int(4))
        case "lectureLost":
            await desk.refresh()
            XCTAssertEqual(desk.book.school.pending.count,1)
        case "lectureResume":
            await desk.refresh()
            XCTAssertTrue(desk.book.school.pending.isEmpty)
            XCTAssertEqual(desk.book.markers.count,1)
            XCTAssertEqual(desk.book.school.local.first?.value.time,15990)
        case "lectureView":
            let marker=try XCTUnwrap(desk.book.markers.first)
            XCTAssertEqual(marker.value.time,11250)
            XCTAssertEqual(marker.value.page,4)
            XCTAssertNil(marker.value.audio)
            XCTAssertNil(marker.value.transcript)
            XCTAssertEqual(marker.lesson?.source.text,rule)
            let plan=AlertPlan(desk.book)
            let alert=try XCTUnwrap(plan.events.first{$0.message?.source=="lecture" && $0.message?.target==marker.id && !$0.ended})
            desk.openAlert(alert)
            XCTAssertEqual(desk.panel,.lecture)
            XCTAssertEqual(desk.lectureSelection,marker.id)
            try await idle(desk)
            desk.postMoment(marker,"answer",["edition":.int(marker.edition),"answer":.string("7")])
            try await idle(desk)
            if !desk.book.school.pending.isEmpty {await desk.refresh()}
            XCTAssertTrue(desk.book.school.pending.isEmpty)
        case "lectureReturn":
            await desk.refresh()
            let marker=try XCTUnwrap(desk.book.markers.first)
            XCTAssertEqual(marker.original,"How do I find the mean?")
            XCTAssertEqual(marker.attempts.count,1)
            XCTAssertEqual(marker.attempts.first?.outcome,"missed")
            XCTAssertTrue(marker.attempts.first?.feedback.contains("prerequisite")==true)
            XCTAssertEqual(marker.lesson?.expected,"4")
            XCTAssertEqual(desk.book.text,rule)
        case "lectureRetimed":
            let key=try quietTake(in:desk.lectureInbox,frames:22_050)
            var id=""
            XCTAssertTrue(desk.changeBook{b in
                b.school.clips.append(LectureClip(id:key,note:n.id,space:n.space))
                id=try b.markMoment(note:n.id,at:0.25,clip:key,page:6)
            })
            desk.editMoment(id){d in
                d.value.before=100;d.value.after=100
                d.value.question="Was the total divided by the count?"
                d.value.transcript="Text entered by the student."
                try d.confirmWindow()
            }
            desk.editMoment(id){$0.value.time=125}
            XCTAssertTrue(try XCTUnwrap(desk.book.localMoment(id)).needsTimingCheck)
        case "lectureAligned":
            let moved=try XCTUnwrap(desk.book.school.local.first{$0.value.page==6})
            XCTAssertEqual(moved.confirmedWindow?.time,250)
            XCTAssertEqual(moved.value.time,125)
            XCTAssertTrue(moved.needsTimingCheck)
            var attempt=desk.book
            XCTAssertThrowsError(try attempt.queueMoment(moved,explain:true))
            XCTAssertTrue(attempt.school.pending.isEmpty)
            let original=try XCTUnwrap(desk.lectureInbox.shortRecording(moved.recording))
            XCTAssertTrue(try desk.recoveredLectureClips().isEmpty)
            desk.editMoment(moved.id){d in d.value.transcript="Corrected local text.";try d.confirmWindow()}
            let corrected=try XCTUnwrap(try desk.files.read(desk.session).localMoment(moved.id))
            XCTAssertTrue(corrected.canSend)
            XCTAssertEqual(corrected.confirmedWindow?.time,125)
            try desk.removeLectureRecording(original)
            let final=try XCTUnwrap(try desk.files.read(desk.session).localMoment(moved.id))
            XCTAssertNil(final.recording)
            XCTAssertEqual(final.value.question,moved.value.question)
            XCTAssertEqual(final.value.transcript,"Corrected local text.")
            XCTAssertFalse(FileManager.default.fileExists(atPath:original.path))
            XCTAssertTrue(desk.book.school.pending.isEmpty)
            XCTAssertEqual(desk.book.markers.first?.attempts.count,1)
        default:XCTFail("Unknown lecture scenario")
        }
    }
}

extension OfflineSessionTests {
    @MainActor private func runPracticeStage(_ desk:Desk,_ stage:String) async throws {
        let passage="Sum an array with a loop. Include the last element every time."
        if stage=="practiceStart" {
            desk.edit(title:"First programs",text:passage)
            desk.signIn();try await idle(desk)
            await desk.confirmEntrance(copy:true);await desk.save()
        }
        if stage=="practiceView" {desk.signIn();try await idle(desk)}
        let n=try XCTUnwrap(desk.book.current),p=try XCTUnwrap(n.textBlock())
        XCTAssertEqual(n.revision,1);XCTAssertEqual(p.text,passage)
        func loop(_ limit:Int)->SectionBlock {["kind":.string("loop"),"program":.object(LoopPlan(limit:limit).fields)]}
        let tests=[[],[4],[1,2,-1,5],[0,-1,0,1,8]]
        if stage=="practiceStart" {
            let src:SectionBlock=["kind":.string("passage"),"revision":.int(n.revision),"block":.string(p.id),
                                  "start":.int(0),"end":.int(p.text.utf16.count)]
            for kind in ["loop","card","check"] {
                XCTAssertTrue(desk.makePractice(n,source:src,style:kind,difficulty:"standard"))
                try await idle(desk)
                if !desk.book.school.pending.isEmpty {await desk.refresh()}
                XCTAssertNil(desk.book.school.pending.first?.problem)
                XCTAssertTrue(desk.book.school.pending.isEmpty)
            }
            let cards=desk.book.practiceCards
            XCTAssertEqual(cards.count,3)
            let original=try XCTUnwrap(cards.first{$0.style=="loop"})
            XCTAssertEqual(original.round?.tests,tests)
            let plan=PackProposal(n,options:PackOptions(goal:"Loop check",wifiOnly:false,practice:original.id),book:desk.book)
            XCTAssertTrue(plan.fits)
            await desk.preparePack(plan)
            let pack=try XCTUnwrap(desk.book.offlinePacks.first)
            XCTAssertEqual(desk.packState(pack),.ready)
            return
        }
        if stage=="practiceResume" || stage=="practiceReturn" {await desk.refresh()}
        let q=try XCTUnwrap(desk.book.practiceCards.first{$0.style=="loop"})
        func status(_ id:String)->PracticeSession.Status? {
            desk.book.school.session?.report(in:desk.book).first{$0.id==id}?.status
        }
        switch stage {
        case "practiceDraft":
            await desk.refresh(quiet:true)
            XCTAssertTrue(desk.offline)
            let written=try XCTUnwrap(desk.book.practiceCards.first{$0.style=="card"})
            let run=desk.book.practiceSet(space:n.space,minutes:15,count:3,early:true)
            XCTAssertEqual(run.selected.count,3)
            XCTAssertTrue(desk.changeBook{b in
                b.school.session=run
                try b.savePracticeDraft(PracticeDraft(written,owner:b.owner,answer:"My working answer"))
                try b.savePracticeDraft(PracticeDraft(q,owner:b.owner,loop:LoopPlan(limit:-1)))
            })
            XCTAssertEqual(status(q.id),.draft)
            XCTAssertTrue(desk.book.school.pending.isEmpty)
        case "practiceOffline":
            XCTAssertEqual(desk.book.practiceDraft(q)?.fields,loop(-1))
            XCTAssertEqual(status(q.id),.draft)
            await desk.refresh(quiet:true)
            XCTAssertTrue(desk.offline)
            await desk.checkPacks()
            let pack=try XCTUnwrap(desk.book.offlinePacks.first)
            XCTAssertEqual(pack.options.practice,q.id)
            XCTAssertEqual(desk.packState(pack),.ready)
            desk.showPractice(card:q.id);XCTAssertEqual(desk.panel,.practice)
            XCTAssertTrue(desk.checkPractice(q,choice:loop(-1),seconds:41))
            try await idle(desk)
            XCTAssertEqual(desk.book.school.pending.count,1)
        case "practiceCold":
            XCTAssertNil(desk.book.practiceDraft(q))
            XCTAssertEqual(status(q.id),.saved)
            let saved=try XCTUnwrap(desk.book.school.pending.first)
            XCTAssertEqual(saved.call.command["choice"]?.object,loop(-1))
            XCTAssertEqual(saved.check?.outcome,"missed")
            XCTAssertEqual(saved.check?.checks?.map(\.actual),[0,0,2,0])
            XCTAssertEqual(saved.check?.checks?.map(\.expected),[0,4,7,8])
            XCTAssertTrue(q.attempts.isEmpty)
        case "practiceLost":
            await desk.refresh()
            XCTAssertEqual(status(q.id),.saved)
            XCTAssertEqual(desk.book.school.pending.count,1)
        case "practiceResume":
            XCTAssertTrue(desk.book.school.pending.isEmpty)
            XCTAssertEqual(status(q.id),.missed)
            XCTAssertEqual(desk.book.school.session?.selected.first{$0.card==q.id}?.operation,q.attempts.first?.id)
            XCTAssertEqual(q.attempts.count,1);XCTAssertEqual(q.version,2)
            let a=try XCTUnwrap(q.attempts.first)
            XCTAssertEqual(a.outcome,"missed");XCTAssertEqual(a.seconds,41)
            XCTAssertEqual(q.next-a.at,600000);XCTAssertEqual(q.history.count,2)
            XCTAssertEqual(desk.packState(try XCTUnwrap(desk.book.offlinePacks.first)),.outdated)
        case "practiceView":
            let original=try XCTUnwrap(q.attempts.first)
            XCTAssertEqual(original.checks?.map(\.input),tests)
            XCTAssertEqual(original.checks?.map(\.actual),[0,0,2,0])
            XCTAssertEqual(q.round?.tests,[[],[5],[2,2,-1,6],[0,-2,0,0,9]])
            let card=try XCTUnwrap(desk.book.practiceCards.first{$0.style=="card"})
            let plan=AlertPlan(desk.book)
            let group=try XCTUnwrap(plan.courses(plan.events).first{$0.id==n.space}?.entries)
            XCTAssertEqual(group.count,2)
            let alert=try XCTUnwrap(group.first{$0.message?.target==card.id})
            XCTAssertTrue(desk.handleAlerts(.snooze,refs:[alert.ref]))
            try await idle(desk)
            let delayed=try XCTUnwrap(AlertPlan(desk.book).events.first{$0.ref==alert.ref})
            XCTAssertGreaterThan(delayed.time,Date())
            let prior=desk.book.alerts.prefs
            var muted=prior;muted.muted.append(n.space)
            XCTAssertTrue(desk.alertChange(.init(kind:.preferences,base:desk.book.alerts.version,value:muted)))
            try await idle(desk)
            let quiet=AlertPlan(desk.book)
            XCTAssertTrue(quiet.courses(quiet.events).isEmpty)
            XCTAssertTrue(desk.alertChange(.init(kind:.preferences,base:desk.book.alerts.version,value:prior)))
            try await idle(desk)
            let resumed=AlertPlan(desk.book)
            let awake=try XCTUnwrap(resumed.courses(resumed.events).first{$0.id==n.space})
            desk.showAlerts(group:Set(awake.entries.map(\.ref)))
            XCTAssertTrue(desk.selectedAlertGroup.contains(delayed.ref))
            desk.openAlert(delayed);try await idle(desk)
            XCTAssertEqual(desk.practiceSelection,card.id)
            XCTAssertTrue(desk.postPractice(card,"edit",["concept":.string("Boundaries"),"prompt":.string("Which index is last?"),
                "expected":.string("count minus one"),"difficulty":.string("short")]))
            try await idle(desk)
            XCTAssertTrue(desk.checkPractice(q,choice:loop(0),seconds:24))
            try await idle(desk)
            if !desk.book.school.pending.isEmpty {await desk.refresh()}
            XCTAssertTrue(desk.book.school.pending.isEmpty)
        case "practiceReturn":
            // A new phone attempt is not another attempt in this iPad session.
            XCTAssertEqual(status(q.id),.missed)
            XCTAssertEqual(desk.book.school.session?.report(in:desk.book).filter{$0.status.accepted}.count,1)
            XCTAssertEqual(q.attempts.map(\.outcome),["missed","correct"])
            XCTAssertEqual(q.attempts.last?.checks?.map(\.actual),[0,5,9,7])
            XCTAssertEqual(q.attempts.last?.checks?.map(\.expected),[0,5,9,7])
            XCTAssertEqual(q.streak,1);XCTAssertFalse(q.mastered)
            let card=try XCTUnwrap(desk.book.practiceCards.first{$0.style=="card"})
            let unfinished=try XCTUnwrap(desk.book.practiceDraft(card))
            XCTAssertEqual(unfinished.answer,"My working answer")
            XCTAssertFalse(unfinished.current(card,owner:desk.book.owner))
            XCTAssertEqual(status(card.id),.changed)
            XCTAssertTrue(card.attempts.isEmpty)
            XCTAssertTrue(desk.book.school.pending.isEmpty)
            XCTAssertEqual(card.round?.concept,"Boundaries")
            XCTAssertEqual(card.round?.expected,"count minus one")
            XCTAssertEqual(card.round?.origin,"edited");XCTAssertEqual(card.edition,2)
            XCTAssertTrue(card.history.contains{$0.prompt?.starts(with:"Complete the original sentence")==true})
            XCTAssertEqual(card.excerpt,passage)
            XCTAssertEqual(desk.book.text,passage)
        default:XCTFail("Unknown practice scenario")
        }
    }
}

extension OfflineSessionTests {
    @MainActor private func runOfficeStage(_ desk:Desk,_ stage:String) async throws {
        let published="The essay is due Tuesday at noon."
        let exception="Can we have another day?"
        let answer="Please discuss your extension at the seminar."
        if stage=="officeStart" {
            desk.edit(title:"Private amendment",text:"Considering a change to Wednesday.")
            desk.signIn();try await idle(desk)
            await desk.confirmEntrance(copy:true);await desk.save()
            let n=try XCTUnwrap(desk.book.current)
            let fact=OfficeFact(question:"When is the essay due?",statement:published,source:"Guide · p3")
            let board=OfficeBoard(title:"Essay",facts:[fact])
            let draft=OfficeDraft(owner:desk.book.owner,space:n.space,value:board)
            XCTAssertTrue(desk.changeBook{try $0.keepOffice(draft)})
            desk.showOffice()
            let screen=OfficeScreen(desk)
            let saved=await screen.run(draft.command)
            XCTAssertTrue(saved)
            let room=try XCTUnwrap(screen.studio)
            XCTAssertEqual(room.edition,1)
            XCTAssertEqual(room.board?.facts,[fact])
            XCTAssertNotNil(room.code)
            XCTAssertTrue(desk.changeBook{$0.office.publications.removeAll{$0.id==draft.id}})
            return
        }
        let code=try XCTUnwrap(ProcessInfo.processInfo.environment["CARRY_VISITOR_TEST"])
        if stage=="officeGuest" {desk.signIn();try await idle(desk)}
        if desk.label=="iPhone" {
            XCTAssertTrue(desk.account?.notes.isEmpty==true)
            let url=try XCTUnwrap(OfficeLink.url(code,scheme:"carry-synthetic"))
            let link=try XCTUnwrap(OfficeLink(url,scheme:"carry-synthetic"))
            desk.showOffice(.visit(link.code))
            let screen=OfficeScreen(desk)
            await screen.load()
            if stage=="officeEnd" {
                XCTAssertTrue(screen.failed)
                XCTAssertNil(screen.visitor)
                XCTAssertTrue(desk.book.office.publications.isEmpty)
                return
            }
            XCTAssertNil(screen.studio);XCTAssertNil(screen.rooms)
            let page=try XCTUnwrap(screen.visitor)
            XCTAssertEqual(page.board.title,"Essay")
            XCTAssertEqual(page.board.facts.map(\.statement),[published])
            if stage=="officeGuest" {
                XCTAssertTrue(page.own.isEmpty)
                for question in ["When is the essay due?",exception] {
                    var draft=VisitorDraft(owner:desk.book.owner,code:code,edition:1)
                    draft.question=question
                    XCTAssertTrue(desk.changeBook{try $0.keepQuestion(draft)})
                    let command=try draft.submit(code)
                    let ok=await screen.run(command)
                    XCTAssertTrue(ok)
                    let repeated=await screen.run(command)
                    XCTAssertTrue(repeated)
                    XCTAssertTrue(desk.changeBook{$0.office.questions.removeAll{$0.id==draft.id}})
                }
            }
            let own=try XCTUnwrap(screen.visitor?.own)
            XCTAssertEqual(own.count,2)
            XCTAssertTrue(own.allSatisfy{$0.member==nil && $0.group==nil})
            let fact=try XCTUnwrap(own.first{$0.state=="cited"})
            XCTAssertEqual(fact.reply,published);XCTAssertEqual(fact.source,"Guide · p3")
            let response=try XCTUnwrap(own.first{$0.question==exception})
            if stage=="officeDelivered" {
                XCTAssertEqual(response.state,"answered")
                XCTAssertEqual(response.reply,answer)
            } else {
                XCTAssertEqual(response.state,"queued");XCTAssertNil(response.reply)
            }
            screen.clear()
            XCTAssertNil(screen.visitor)
            return
        }
        await desk.refresh()
        if stage=="officeWithdraw" {
            desk.showOffice()
            let screen=OfficeScreen(desk)
            await screen.load()
            let first=try XCTUnwrap(screen.rooms?.first)
            let done=await screen.run(first.command("revoke"))
            XCTAssertTrue(done)
            XCTAssertEqual(screen.studio?.state,"revoked")
            XCTAssertNil(screen.studio?.code);XCTAssertNil(screen.studio?.board)
            return
        }
        let notice=try XCTUnwrap(AlertPlan(desk.book).events.first{$0.message?.source=="office" && !$0.ended})
        desk.openAlert(notice);try await idle(desk)
        XCTAssertEqual(desk.panel,.office)
        let screen=OfficeScreen(desk)
        await screen.load()
        let room=try XCTUnwrap(screen.studio),g=try XCTUnwrap(room.groups?.first)
        XCTAssertEqual(g.id,screen.selected)
        XCTAssertEqual(g.waiting.map(\.question),[exception])
        XCTAssertEqual(room.individual?.first?.reply,published)
        XCTAssertEqual(desk.book.text,"Considering a change to Wednesday.")
        let recipients=Set(g.waiting.map(\.id))
        if stage=="officeDraft" {
            let saved=await screen.run(room.decision("draft",g,recipients,answer:answer))
            XCTAssertTrue(saved)
            XCTAssertEqual(screen.studio?.groups?.first?.state,"draft")
        } else if stage=="officeApprove" {
            XCTAssertEqual(g.state,"draft")
            let proposal=try XCTUnwrap(screen.reviewReply(g.id,selected:recipients))
            XCTAssertEqual(proposal.kind,"approve")
            XCTAssertEqual(proposal.answer,answer)
            XCTAssertEqual(proposal.targets.map(\.question),[exception])
            XCTAssertEqual(proposal.people,1)
            XCTAssertNil(screen.reviewReply(g.id,selected:[]))
            let approved=await screen.confirmReply(proposal)
            XCTAssertTrue(approved)
            let exact=try XCTUnwrap(screen.studio?.groups?.first)
            XCTAssertEqual(exact.state,"approved")
            XCTAssertNil(exact.waiting.first?.sent)
            let stale=await screen.confirmReply(proposal)
            XCTAssertFalse(stale)
            let reviewed=try XCTUnwrap(screen.reviewReply(exact.id,selected:recipients))
            XCTAssertEqual(reviewed.kind,"send")
            XCTAssertEqual(reviewed.targets,proposal.targets)
            let delivered=await screen.confirmReply(reviewed)
            XCTAssertTrue(delivered)
            XCTAssertEqual(screen.studio?.groups?.first?.state,"sent")
            XCTAssertEqual(screen.studio?.groups?.first?.questions.filter{$0.sent != nil}.count,1)
            let repeatSend=await screen.confirmReply(reviewed)
            XCTAssertFalse(repeatSend)
        } else {XCTFail("Unknown office stage")}
    }
}

extension OfflineSessionTests {
    @MainActor private func runPaperStage(_ desk:Desk,_ stage:String)async throws {
        let text="River survey at midday."
        if stage=="paperStart" {
            desk.edit(title:"Exercises",text:text)
            desk.signIn();try await idle(desk)
            await desk.confirmEntrance(copy:true);await desk.save()
        }
        if stage=="paperView" {desk.signIn();try await idle(desk)}
        let n=try XCTUnwrap(desk.book.current)
        XCTAssertEqual(n.textBlock()?.text,text)
        func tasks()->[ProjectTask] {desk.account?.spaces.first{$0.id==n.space}?.details.tasks ?? []}
        func task(_ value:ProjectTask)async throws {
            let result=await desk.organize(n.space,["kind":.string("task"),"task":.object(value.fields)])
            XCTAssertNotNil(result?.receipt)
        }
        func flush()async throws {
            try await idle(desk)
            if !desk.book.paperQueue.isEmpty {await desk.refresh()}
            XCTAssertNil(desk.book.paperQueue.first?.problem)
            XCTAssertTrue(desk.book.paperQueue.isEmpty)
        }
        switch stage {
        case "paperStart":
            for title in ["Check graph","Read page","Draw bridge"] {try await task(ProjectTask(title:title,note:n.id))}
            let a=try XCTUnwrap(desk.account)
            XCTAssertNotNil(desk.submitPaper(n.space,["kind":.string("issue"),"batch":.string(newID()),
                "day":.string("2027-01-10"),"cursor":.string(a.cursor),"tasks":.strings(tasks().map(\.id))]))
            try await flush()
            XCTAssertEqual(desk.book.paperShelf.pages.count,1)
            let data=try PaperDocument.pdf(desk.book.paperShelf.pages,project:"Study")
            XCTAssertTrue(data.starts(with:Data("%PDF".utf8)))
        case "paperView":
            XCTAssertEqual(desk.book.paperShelf.pages.first?.rows.map(\.title),["Check graph","Read page","Draw bridge"])
        case "paperPhoto":
            let sample=UIGraphicsImageRenderer(size:CGSize(width:220,height:300)).image {ctx in
                UIColor.white.setFill();ctx.fill(CGRect(x:0,y:0,width:220,height:300))
                UIColor.black.setStroke();ctx.cgContext.strokeEllipse(in:CGRect(x:20,y:60,width:100,height:110))
            }
            let page=try XCTUnwrap(desk.book.paperShelf.pages.first)
            var readings=page.rows.indices.map{PaperReading($0,seen:"unclear",confidence:0,matched:false)}
            readings[0].choice="confirmed";readings[1].choice="confirmed"
            try desk.keepScan(space:n.space,id:newID(),file:newID(),bytes:try XCTUnwrap(sample.pngData()),name:"Study.png",
                page:page,automatic:false,readings:readings,suggestions:["Check the bend"])
            try await idle(desk)
            XCTAssertTrue(desk.book.paperQueue.first?.needsPhoto==true)
            XCTAssertTrue(tasks().allSatisfy{!$0.done})
        case "paperCold":
            let queued=try XCTUnwrap(desk.book.paperQueue.first)
            let item=try XCTUnwrap(queued.original)
            XCTAssertEqual(try desk.paperPhotos.read(item).sha256,item.sha256)
            XCTAssertEqual(Set(desk.book.activeChanges.map(\.id)),[item.id,queued.id])
        case "paperRename":
            // Signing the phone in advanced the workspace cursor. Editing in
            // the project requires the latest snapshot, even after relaunch.
            await desk.refresh()
            try await idle(desk)
            var row=try XCTUnwrap(tasks().first{$0.title=="Read page"})
            row.title="Check appendix";try await task(row)
            try await task(ProjectTask(title:"Added after printing"))
        case "paperLost":
            await desk.refresh()
            let queued=try XCTUnwrap(desk.book.paperQueue.first)
            XCTAssertTrue(queued.uploaded)
            XCTAssertNil(queued.problem)
            XCTAssertTrue(tasks().allSatisfy{!$0.done})
        case "paperResume":
            await desk.refresh()
            try await flush()
            XCTAssertEqual(desk.book.paperShelf.scans.count,1)
            let scan=try XCTUnwrap(desk.book.paperShelf.scans.first)
            XCTAssertEqual(scan.rows.map(\.state),["completed","review","review"])
            XCTAssertEqual(tasks().filter(\.done).map(\.title),["Check graph"])
            XCTAssertEqual(tasks().count,4)
            XCTAssertTrue(try desk.paperPhotos.drafts().isEmpty)
        case "paperCheck":
            await desk.refresh()
            let scan=try XCTUnwrap(desk.book.paperShelf.scans.first)
            let source=await desk.readFile(n.space,scan.file,scan.revision,include:"original")
            XCTAssertEqual(source?.original?.sha256,scan.digest)
            XCTAssertNotNil(desk.submitPaper(n.space,["kind":.string("undo"),"scan":.string(scan.id),"version":.int(1),"index":.int(0)]))
            try await flush()
            XCTAssertTrue(tasks().allSatisfy{!$0.done})
            XCTAssertNotNil(desk.submitPaper(n.space,["kind":.string("add"),"scan":.string(scan.id),"version":.int(2),
                "task":.string(newID()),"title":.string("Check the river bend"),"suggestion":.int(0)]))
            try await flush()
        case "paperReturn":
            await desk.refresh()
            XCTAssertEqual(desk.book.paperShelf.scans.first?.rows.first?.state,"undone")
            XCTAssertEqual(tasks().map(\.title),["Check graph","Check appendix","Draw bridge","Added after printing","Check the river bend"])
            XCTAssertTrue(tasks().allSatisfy{!$0.done})
            let original=try XCTUnwrap(desk.book.paperShelf.scans.first)
            let plan=try XCTUnwrap(PaperFollowUp(desk.book,space:n.space,after:original.id))
            XCTAssertEqual(plan.lines.map(\.origin),[.open,.changed,.open,.additional,.handwritten])
            let command=try plan.issue(in:desk.book,day:plan.day,excluding:[])
            XCTAssertNotNil(desk.submitPaper(n.space,command));try await flush()
            let latest=try XCTUnwrap(desk.book.paperShelf.pages.first)
            XCTAssertEqual(latest.rows.map(\.title),tasks().map(\.title))
            XCTAssertEqual(latest.day,Calendar.agenda(plan.zone).dayKey(plan.day))
        case "paperFirst","paperSecond":
            await desk.refresh();try await idle(desk)
            let second=stage=="paperSecond",page=try XCTUnwrap(desk.book.paperShelf.pages.first)
            XCTAssertEqual(page.rows.count,5)
            try readPrintedPlan(desk,page,second:second);try await flush()
            let scan=try XCTUnwrap(desk.book.paperShelf.scans.first)
            XCTAssertEqual(scan.page,page.id)
            XCTAssertEqual(scan.completed,1)
            XCTAssertEqual(scan.rows.map(\.state),second ? ["already","blank","completed","blank","blank"]:["completed","blank","blank","blank","blank"])
            XCTAssertEqual(tasks().filter(\.done).map(\.title),second ? ["Check graph","Draw bridge"]:["Check graph"])
        case "paperUndoOne":
            await desk.refresh();try await idle(desk)
            let scan=try XCTUnwrap(desk.book.paperShelf.scans.first)
            XCTAssertEqual(scan.rows[2].state,"completed")
            XCTAssertNotNil(desk.submitPaper(n.space,["kind":.string("undo"),"scan":.string(scan.id),"version":.int(scan.version),"index":.int(2)]))
            try await flush()
            XCTAssertEqual(tasks().filter(\.done).map(\.title),["Check graph"])
            XCTAssertEqual(desk.book.paperShelf.scans.first?.rows[2].state,"undone")
        case "paperSketch":
            try keepOfflineDiagram(desk,space:n.space)
            try await idle(desk)
            XCTAssertTrue(desk.book.paperQueue.first?.needsPhoto==true)
        case "paperSketchCold":
            let post=try XCTUnwrap(desk.book.paperQueue.first)
            let item=try XCTUnwrap(post.original)
            XCTAssertEqual(try desk.paperPhotos.read(item).sha256,item.sha256)
            XCTAssertEqual(post.call.command["mapping"]?.string,"notebook")
            XCTAssertEqual(post.call.command["suggestions"]?.array.count,2)
            XCTAssertEqual(tasks().count,5)
        case "paperChoose":
            await desk.refresh();try await flush()
            let scan=try XCTUnwrap(desk.book.paperShelf.scans.first)
            XCTAssertNil(scan.page);XCTAssertTrue(scan.rows.isEmpty)
            XCTAssertEqual(scan.suggestions.count,2)
            XCTAssertEqual(tasks().count,5)
            let plan=try XCTUnwrap(PaperFollowUp(desk.book,space:n.space,after:scan.id))
            XCTAssertNotNil(desk.submitPaper(n.space,["kind":.string("add"),"scan":.string(scan.id),"version":.int(scan.version),
                "task":.string(newID()),"title":.string("Verify length"),"suggestion":.int(1)]))
            XCTAssertFalse(desk.book.canPrintTasks(n.space))
            try await flush()
            XCTAssertThrowsError(try plan.issue(in:desk.book,day:plan.day,excluding:[]))
            XCTAssertEqual(tasks().count,6)
        case "paperTomorrow":
            await desk.refresh();try await idle(desk)
            let scan=try XCTUnwrap(desk.book.paperShelf.scans.first)
            XCTAssertNil(scan.page)
            XCTAssertEqual(scan.added.map(\.title),["Verify length"])
            XCTAssertEqual(scan.added.first?.suggestion,1)
            let source=await desk.readFile(n.space,scan.file,scan.revision,include:"original")
            XCTAssertEqual(source?.original?.sha256,scan.digest)
            let plan=try XCTUnwrap(PaperFollowUp(desk.book,space:n.space,after:scan.id))
            let calendar=Calendar.agenda(plan.zone)
            XCTAssertEqual(calendar.dayKey(plan.day),calendar.move(calendar.dayKey(Date()),by:1))
            XCTAssertEqual(plan.lines.map(\.task.title),["Check appendix","Draw bridge","Added after printing","Check the river bend","Verify length"])
            XCTAssertEqual(plan.lines.last?.origin,.handwritten)
            let command=try plan.issue(in:desk.book,day:plan.day,excluding:[])
            let batch=try XCTUnwrap(desk.submitPaper(n.space,command));try await flush()
            let pages=try XCTUnwrap(desk.book.paperShelf.edition(batch,space:n.space))
            XCTAssertEqual(pages.flatMap{$0.rows.map(\.task)},plan.lines.map(\.id))
            XCTAssertEqual(pages.first?.day,calendar.dayKey(plan.day))
            XCTAssertTrue(try PaperDocument.pdf(pages,project:"Study").starts(with:Data("%PDF".utf8)))
        default:XCTFail("Unknown paper stage")
        }
    }
}

extension OfflineSessionTests {
    @MainActor private func runSwitchbookStage(_ desk:Desk,_ stage:String)async throws {
        let text="David paid for ten lessons and has attended five."
        if stage=="switchbookStart" {
            desk.edit(title:"Group register",text:text)
            desk.signIn();try await idle(desk)
            await desk.confirmEntrance(copy:true);await desk.save()
        }
        if stage=="switchbookView" {desk.signIn();try await idle(desk)}
        let note=try XCTUnwrap(desk.book.current)
        XCTAssertEqual(note.textBlock()?.text,text)
        func current()throws->SavedTool {
            let value=try XCTUnwrap(desk.book.tools.first)
            XCTAssertEqual(value.space,note.space)
            XCTAssertEqual(value.sources,[ToolAnchor(note)])
            XCTAssertTrue(value.current(desk.book))
            return value
        }
        func waitForReceipt()async throws {
            try await idle(desk)
            if !desk.book.toolQueue.isEmpty {await desk.refresh()}
            XCTAssertNil(desk.book.toolQueue.first?.problem)
            XCTAssertTrue(desk.book.toolQueue.isEmpty)
            XCTAssertTrue(desk.stored)
        }
        func plan(_ t:SavedTool)throws->ToolPreview {
            let next=try t.book.control(1,row:t.book.rows[0].id,on:t.book.day())
            return try desk.book.planTool("add",reason:"One paired lesson.",current:t,book:next)
        }
        switch stage {
        case "switchbookStart":
            let draft=try ToolDraft.from(note,kind:"tutoring",zone:"UTC")
            let proposal=try desk.book.planTool("preview",reason:"Review lesson attendance.",book:draft.chosen,
                                               space:note.space,sources:draft.sources)
            XCTAssertEqual(proposal.report.totals.first?.value,"5")
            XCTAssertTrue(desk.submitTool(proposal))
            try await waitForReceipt()
            XCTAssertEqual(try current().state,"preview")
        case "switchbookView":
            let tool=try current()
            XCTAssertTrue(desk.book.alerts.messages.contains{$0.source=="tool" && $0.target==tool.id && $0.active})
            let call=try desk.book.planTool("activate",reason:"Start the register.",current:tool)
            XCTAssertTrue(desk.submitTool(call));try await waitForReceipt()
            XCTAssertEqual(try current().state,"active")
        case "switchbookOffline":
            let entry=try plan(current())
            XCTAssertEqual(entry.report.totals.first?.value,"4")
            XCTAssertTrue(desk.submitTool(entry));try await idle(desk)
            XCTAssertEqual(desk.book.toolQueue.count,1)
            XCTAssertEqual(try current().report.totals.first?.value,"5")
        case "switchbookCold":
            let entry=try XCTUnwrap(desk.book.toolQueue.first)
            XCTAssertEqual(entry.call.rule,1)
            XCTAssertEqual(desk.book.activeChanges.map(\.id),[entry.id])
            XCTAssertEqual(try ToolFile.open(ToolFile(pending:entry.call).bytes()).book?.rows.count,3)
            XCTAssertTrue(desk.stored)
        case "switchbookChange":
            await desk.refresh()
            let t=try current(),phrase="From today, paired lessons use half a credit."
            let rule=try XCTUnwrap(ToolRefinement(phrase,in:t.book).rule)
            let copy=try t.book.revise(from:rule.from,formulas:rule.formulas,retroactive:false)
            let p=try desk.book.planTool("policy",reason:phrase,current:t,book:copy)
            XCTAssertTrue(p.changes.isEmpty)
            XCTAssertTrue(desk.submitTool(p));try await waitForReceipt()
            XCTAssertEqual(try current().rule,2)
        case "switchbookConflict":
            await desk.refresh()
            let item=try XCTUnwrap(desk.book.toolQueue.first)
            XCTAssertNotNil(item.problem)
            XCTAssertEqual(item.call.rule,1)
            XCTAssertEqual(item.call.expected.totals.first?.value,"4")
            XCTAssertEqual(try current().rule,2)
            XCTAssertEqual(try current().report.totals.first?.value,"5")
            await desk.refresh()
            XCTAssertEqual(desk.book.toolQueue,[item])
        case "switchbookLost":
            let item=try XCTUnwrap(desk.book.toolQueue.first)
            let p=try ToolRestore.rebase(item,onto:current(),notebook:desk.book)
            XCTAssertEqual(p.report.totals.first?.value,"4.5")
            XCTAssertTrue(desk.submitTool(p,replacing:item));try await idle(desk)
            XCTAssertEqual(desk.book.toolQueue.first?.id,p.post.id)
            XCTAssertEqual(try current().book.rows.count,2)
        case "switchbookReceipt":
            await desk.refresh()
            try await waitForReceipt()
            let t=try current()
            XCTAssertEqual(t.report.totals.first?.value,"4.5")
            XCTAssertEqual(t.history.filter{$0.kind=="add"}.count,1)
            XCTAssertEqual(t.book.rows.map(\.rule),[1,1,2])
            XCTAssertEqual(try ToolFile.open(ToolFile(data:t).bytes()).data?.history.last?.after.first?.value,"4.5")
        case "switchbookLater":
            await desk.refresh()
            let t=try current()
            XCTAssertEqual(t.report.totals.first?.value,"4.5")
            let r=ToolRow(day:t.book.day(),rule:2,cells:["name":"Noor","event":"Paid","quantity":"3"])
            let changed=try t.book.updating(r,adding:true)
            let plan=try desk.book.planTool("add",reason:"New student.",current:t,book:changed)
            XCTAssertTrue(desk.submitTool(plan));try await waitForReceipt()
        case "switchbookReverse":
            await desk.refresh()
            let t=try current(),e=try XCTUnwrap(t.history.first{$0.kind=="policy"})
            let copy=try t.reversing(e)
            let reverse=try desk.book.planTool("reverse",reason:"Restore the earlier rate.",current:t,book:copy,retroactive:true,reverseOf:e.version)
            XCTAssertEqual(reverse.report.totals.map(\.value),["4","3"])
            XCTAssertTrue(desk.submitTool(reverse));try await waitForReceipt()
        case "switchbookReopen":
            await desk.refresh()
            let t=try current()
            XCTAssertEqual(t.history.last?.reverseOf,3)
            XCTAssertEqual(t.rule,3)
            XCTAssertEqual(t.report.totals.map(\.value),["4","3"])
            let copy=try ToolFile.open(ToolFile(data:t).bytes()).workingCopy()
            XCTAssertEqual(try copy.report().totals,t.report.totals)
            XCTAssertEqual(copy.rows.count,4)
            XCTAssertTrue(copy.rows.allSatisfy{$0.source==nil})
        default:XCTFail("Unknown register stage")
        }
    }
}

extension OfflineSessionTests {
    @MainActor private func runFamiliesStage(_ desk:Desk,_ stage:String)async throws {
        let cases:[(String,String)]=[
            ("coursework","Sketch due 2028-04-01\nSubmission requires Sketch due 2028-04-02"),
            ("training","Press 3 × 10"),
            ("tutoring","David paid for ten lessons and has attended five."),
            ("orders","Oven | Capacity | 09:00 | 11:30 | 12\nSun | Pickup | 09:30 | 10:00 | 5\nPear | Request | 09:30 | 10:30 | 4"),
            ("exams","Date | Subject | Exam date | Concept to practise | Review minutes | Available minutes that day | Needs practice\n2028-02-29 | Geometry | 2028-03-01 | Angles | 30 | 45 | yes\n2028-02-29 | Biology | 2028-03-07 | Roots | 20 | 45 | yes\n2028-03-02 | Ecology | 2028-03-09 | Trees | 5 | 25 | yes"),
            ("invoices","Arch | Proof | 1 | USD | 50 | yes\nArch | Drawing | 1 | USD | 50 | no\nArch | Held | 1 | USD | 50 | no"),
            ("production","Draft A | Draft | Bridge | no | 10:00\nDraft B | Draft | Bridge | no | 11:00\nDraft C | Draft | Window | no | 12:00\nTake 3 | Take | Bridge | no | 09:30"),
            ("expenses","Lunch | Food | GBP | 12 | yes\nBus | Trip | NGN | 450 | yes\nTea | Food | GBP | 3 | no"),
            ("packing","Jacket | Talk, Dinner | Packed\nShirt | Talk | Available\nCoat | Talk, Dinner | Available\nWrap | Dinner | Available")
        ]
        let counts=[2,1,2,3,3,3,4,3,4]
        if stage=="familiesStart" {
            desk.edit(title:"Notes for a workshop",text:"Nine fresh examples.")
            desk.signIn();try await idle(desk)
            await desk.confirmEntrance(copy:true);await desk.save()
        } else if stage=="familiesView" {desk.signIn();try await idle(desk)}
        else if stage=="familiesDeliver" {
            // The app deliberately limits a single pass to eight tool changes.
            for _ in 0..<3 where !desk.book.toolQueue.isEmpty {await desk.refresh()}
        } else if !["familiesQueue","familiesCold"].contains(stage) {await desk.refresh()}
        if stage=="familiesLost" {
            XCTAssertEqual(desk.book.toolQueue.count,9)
            XCTAssertTrue(desk.book.toolQueue.allSatisfy{$0.problem==nil})
            return
        }
        let project=try XCTUnwrap(desk.account?.spaces.first)
        func send(_ preview:ToolPreview) async throws {
            XCTAssertTrue(desk.submitTool(preview))
            try await idle(desk)
            if !desk.book.toolQueue.isEmpty {await desk.refresh()}
            XCTAssertNil(desk.book.toolQueue.first?.problem)
            XCTAssertTrue(desk.book.toolQueue.isEmpty)
        }
        func active(_ family:String)throws->SavedTool {
            try XCTUnwrap(desk.book.tools.first{$0.book.kind==family && $0.history.first?.kind=="preview"})
        }
        func check(_ t:SavedTool,_ edited:Bool)throws {
            let b=t.book,r=t.report,values=r.totals.map(\.value)
            let original=cases.first{$0.0==b.kind}!.1
            XCTAssertEqual(desk.book.note(t.sources[0].note)?.textBlock()?.text,original)
            XCTAssertEqual(try b.report(),r)
            switch b.kind {
            case "coursework":
                XCTAssertEqual(r.rows[1].notes,[edited ? "Ready to submit":"Blocked by Sketch"])
            case "training":
                XCTAssertEqual(r.rows[0].cells["target"],"30")
                XCTAssertEqual(values,[edited ? "24":"30"])
            case "tutoring":XCTAssertEqual(values,[edited ? "4.5":"5"])
            case "orders":
                XCTAssertEqual(r.rows[2].notes.first,edited ? "1 slot short":"3 slots free")
                if edited {XCTAssertEqual(r.moves?.first?.start,"10:00")}
                XCTAssertEqual(b.rows[1].cells["slots"],"5")
            case "exams":
                XCTAssertEqual(values,edited ? ["30","25"]:["50","5"])
                XCTAssertEqual(b.rows[1].cells["exam"],"2028-03-07")
                if !edited {XCTAssertEqual(r.moves?.first?.day,"2028-03-02")}
            case "invoices":
                XCTAssertEqual(values,[edited ? "100":"50"])
                let draft=try ToolSummary(tool:t,customer:"Arch",unit:"USD")
                XCTAssertFalse(draft.text.contains("Held"))
                XCTAssertTrue(draft.text.contains(edited ? "100 USD":"50 USD"))
            case "production":
                XCTAssertEqual(r.rows[0].notes,[edited ? "Bridge · Take 3":"Missing shot · Bridge"])
                XCTAssertEqual(r.rows[1].notes,r.rows[0].notes)
                XCTAssertEqual(r.rows[2].notes,["Missing shot · Window"])
            case "expenses":XCTAssertEqual(values,edited ? ["9","450"]:["12","450"])
            case "packing":XCTAssertEqual(r.advice,[edited ? "Minimum extra pieces for full coverage · 1 · Coat":"Every planned event is covered."])
            default:XCTFail("Unexpected family")
            }
        }
        for (i,pair) in cases.enumerated(){
            let (kind,text)=pair
            if stage=="familiesStart" {
                desk.new(in:project)
                desk.edit(title:ToolFamily.label(kind),text:text);await desk.save()
                let n=try XCTUnwrap(desk.book.current)
                let draft=try ToolDraft.from(n,kind:kind,zone:"UTC")
                XCTAssertEqual(draft.chosen.rows.count,counts[i],kind)
                XCTAssertTrue(draft.chosen.rows.allSatisfy{$0.source?.note==n.id})
                let p=try desk.book.planTool("preview",reason:"Review new entries.",book:draft.chosen,space:n.space,sources:draft.sources)
                try await send(p)
                try check(active(kind),false)
                continue
            }
            var t=try active(kind)
            switch stage {
            case "familiesView":
                XCTAssertEqual(t.state,"preview")
                try check(t,false)
                try await send(desk.book.planTool("activate",reason:"Use these controls.",current:t))
            case "familiesRate":
                if kind=="tutoring" {
                    let p=try XCTUnwrap(ToolRefinement("Paired lessons use half a credit",in:t.book).rule)
                    let rate=try t.book.revise(from:p.from,formulas:p.formulas,retroactive:false)
                    try await send(desk.book.planTool("policy",reason:"Paired rate",current:t,book:rate))
                }
            case "familiesEdit","familiesQueue":
                var next=t.book
                let first=next.rows[0]
                var action="correct"
                switch kind {
                case "coursework":next=try next.control(0,row:first.id,on:next.day())
                case "training":
                    var row=first;row.cells["reps"]="8"
                    next=try next.updating(row,adding:false)
                case "tutoring":
                    if t.rule==1 {
                        let p=try XCTUnwrap(ToolRefinement("Paired lessons use half a credit",in:next).rule)
                        let rate=try next.revise(from:p.from,formulas:p.formulas,retroactive:false)
                        try await send(desk.book.planTool("policy",reason:"Paired rate",current:t,book:rate))
                        t=try active(kind)
                    }
                    action="add"
                    next=try t.book.control(1,row:first.id,on:t.book.day())
                case "orders":next=try next.control(0,row:next.rows[2].id,on:next.day())
                case "exams":
                    let move=try XCTUnwrap(t.report.moves?.first)
                    next=try next.updating(move.moving(next.rows[1]),adding:false)
                case "invoices":next=try next.control(0,row:next.rows[1].id,on:next.day())
                case "production":next=try next.control(0,row:next.rows[3].id,on:next.day())
                case "expenses":
                    var row=first;row.cells["amount"]="9"
                    next=try next.updating(row,adding:false)
                case "packing":next=try next.control(1,row:first.id,on:next.day())
                default:XCTFail("Missing control")
                }
                let proposal=try desk.book.planTool(action,reason:"Review the changed entry.",current:t,book:next)
                if stage=="familiesQueue" {
                    XCTAssertTrue(desk.submitTool(proposal))
                    try await idle(desk)
                    XCTAssertEqual(desk.book.toolQueue.count,i+1)
                    try check(active(kind),false)
                } else {
                    try await send(proposal)
                    try check(active(kind),true)
                }
            case "familiesCold":
                let post=try XCTUnwrap(desk.book.toolQueue.first{$0.call.tool==t.id})
                let call=post.call
                XCTAssertEqual(post.base,t.book)
                XCTAssertEqual(call.expected,try call.book.report())
                XCTAssertTrue(desk.book.activeChanges.contains{$0.id==post.id})
                let copy=try ToolFile.open(ToolFile(pending:call).bytes())
                XCTAssertEqual(copy.book,call.book)
                try check(t,false)
            case "familiesDeliver","familiesInspect":
                try check(t,true)
                XCTAssertEqual(t.history.count,kind=="tutoring" ? 4:3)
            case "familiesReopen":
                try check(t,true)
                let archive=try ToolFile.open(ToolFile(data:t).bytes())
                XCTAssertEqual(archive.data?.history,t.history)
                let copy=try archive.workingCopy()
                let p=try desk.book.planTool("import",reason:"Review imported copy.",book:copy,space:t.space,sources:t.sources)
                try await send(p)
            case "familiesCopies":
                let imported=try XCTUnwrap(desk.book.tools.first{$0.book.kind==kind && $0.history.first?.kind=="import"})
                try check(imported,true)
                XCTAssertEqual(imported.state,"preview")
                XCTAssertFalse(imported.book.rows.contains{$0.source != nil})
                XCTAssertNotEqual(t.id,imported.id)
            case "familiesUndo":
                let event=try XCTUnwrap(t.history.last)
                let next=try t.reversing(event)
                let p=try desk.book.planTool("reverse",reason:"Restore the earlier entry.",current:t,book:next,reverseOf:event.version)
                try await send(p)
                try check(active(kind),false)
            case "familiesConfirm":
                XCTAssertEqual(t.history.last?.kind,"reverse")
                try check(t,false)
                XCTAssertEqual(t.history.dropLast().last?.after,t.history.last?.before)
            default:XCTFail("Unknown library stage")
            }
        }
        XCTAssertEqual(desk.book.toolQueue.count,["familiesQueue","familiesCold"].contains(stage) ? 9:0)
    }
}

// Two independent iPad editors share a session and one service note. Each
// stage exits the simulator process before the next editor reads the files.
extension OfflineSessionTests {
    @MainActor private func runWindowStage(_ desk:Desk,_ stage:String,vault:any SessionVault) async throws {
        let original="The river rose."
        let west="The west bank rose 12 cm."
        let east="The east bank rose 7 cm."
        let merged="The west bank rose 5 cm more than the east."
        @MainActor func checkOriginals() async throws {
            await desk.perform(Call(action:"history",note:desk.book.selected))
            XCTAssertEqual(desk.history.map(\.revision),[3,2,1])
            XCTAssertEqual(desk.history.map{$0.textBlock()?.text},[merged,west,original])
            XCTAssertEqual(desk.history.filter{$0.hasOriginals==true}.map(\.revision),[3])
            let latest=try XCTUnwrap(desk.history.first)
            let previous=try XCTUnwrap(desk.history.last)
            XCTAssertFalse(desk.mayReadOriginals(previous))
            let value=await desk.readOriginals(latest)
            let result=try XCTUnwrap(value)
            XCTAssertTrue(result.matches(latest))
            XCTAssertFalse(result.matches(previous))
            XCTAssertEqual(result.accepted.text,west)
            XCTAssertEqual(result.proposed.text,east)
            XCTAssertEqual(result.accepted.author,"iPad")
            XCTAssertEqual(result.proposed.author,"iPad")
            XCTAssertEqual(desk.book.text,merged)
            XCTAssertNil(desk.book.local)
            desk.panel=nil
            XCTAssertFalse(desk.mayReadOriginals(latest))
        }
        if stage=="windowStart" {
            desk.edit(title:"Tidal observations",text:original)
            desk.signIn()
            try await idle(desk)
            XCTAssertNotNil(desk.entrance)
            await desk.confirmEntrance(copy:true)
            await desk.save()
            let session=try XCTUnwrap(desk.session)
            XCTAssertEqual(desk.book.current?.revision,1)
            let second=desk.files.atWindow(UUID())
            try second.write(desk.book.separateWindow(),session:session)
            XCTAssertEqual(try second.read(session).text,original)
            return
        }
        if stage=="windowPhone" {
            desk.signIn()
            try await idle(desk)
            let item=try XCTUnwrap(desk.account?.notes.first)
            desk.select(item.id)
            XCTAssertEqual(desk.book.current?.revision,3)
            XCTAssertEqual(desk.book.text,merged)
            XCTAssertTrue(desk.account?.reviews.isEmpty==true)
            XCTAssertEqual(desk.account?.notes.count,1)
            try await checkOriginals()
            return
        }
        let session=try XCTUnwrap(desk.session)
        let windows=try desk.files.otherWindows(session)
        XCTAssertEqual(windows.count,1)
        let slot=try XCTUnwrap(windows.first)
        let files=desk.files.atWindow(try XCTUnwrap(slot.id))
        XCTAssertEqual(try files.otherWindows(session),[WindowSlot(id:nil)])
        if stage=="windowFirstSave" {
            XCTAssertEqual(desk.book.local?.pending?.text,west)
            let waiting=try files.read(session).local?.pending
            XCTAssertEqual(waiting?.text,east)
            await desk.save()
            XCTAssertEqual(desk.book.current?.revision,2)
            XCTAssertEqual(desk.book.text,west)
            XCTAssertNil(desk.book.local)
            XCTAssertEqual(try files.read(session).local?.pending,waiting)
            return
        }
        let second=Desk(files:files,vault:vault)
        XCTAssertEqual(desk.session,second.session)
        XCTAssertEqual(desk.book.selected,second.book.selected)
        let left=Selection(start:4,length:4),right=Selection(start:9,length:4)
        switch stage {
        case "windowOffline":
            desk.edit(text:west,selection:left)
            second.edit(text:east,selection:right)
            XCTAssertEqual(desk.competitor,slot)
            XCTAssertEqual(second.competitor,WindowSlot(id:nil))
            await desk.save()
            await second.save()
            XCTAssertTrue(desk.offline && second.offline)
            XCTAssertNotNil(desk.book.local?.pending)
            XCTAssertNotNil(second.book.local?.pending)
            XCTAssertTrue(desk.stored && second.stored)
        case "windowRecover":
            XCTAssertEqual(desk.book.selection,left)
            XCTAssertEqual(second.book.selection,right)
            let a=try XCTUnwrap(desk.book.local?.pending),b=try XCTUnwrap(second.book.local?.pending)
            XCTAssertEqual(a.text,west)
            XCTAssertEqual(b.text,east)
            XCTAssertEqual(a.note,b.note)
            XCTAssertEqual(a.block,b.block)
            XCTAssertEqual(a.base,1)
            XCTAssertEqual(b.base,1)
            XCTAssertNotEqual(a.operation,b.operation)
            XCTAssertEqual(desk.competitor,slot)
            desk.panel = .windowDrafts
            let pair=try XCTUnwrap(try desk.windowComparisons().first)
            XCTAssertEqual(pair.here.text,west)
            XCTAssertEqual(pair.there.text,east)
            XCTAssertEqual(pair.there.selectedText,"bank")
            XCTAssertEqual(pair.id,slot)
            XCTAssertTrue(desk.followSelection(pair))
            XCTAssertEqual(desk.book.selection,Selection(start:9,length:4))
            XCTAssertEqual(second.book.selection,right)
            XCTAssertEqual(desk.book.local?.pending,a)
            XCTAssertEqual(second.book.local?.pending,b)
            XCTAssertEqual(try desk.files.read(session).selection,desk.book.selection)
            XCTAssertFalse(desk.followSelection(pair))
        case "windowSecondSave":
            XCTAssertEqual(second.book.local?.pending?.text,east)
            await second.save()
            XCTAssertEqual(second.book.current?.revision,2)
            XCTAssertEqual(second.book.text,west)
            XCTAssertEqual(second.selectedReview?.write.text,east)
            XCTAssertEqual(second.selectedReview?.write.base,1)
            XCTAssertEqual(second.panel,.review)
            XCTAssertNil(second.book.local)
        case "windowResolve":
            let review=try XCTUnwrap(second.selectedReview)
            let current=try XCTUnwrap(second.book.current)
            XCTAssertEqual(current.revision,2)
            XCTAssertEqual(second.book.text,west)
            XCTAssertEqual(review.write.text,east)
            XCTAssertTrue(second.canKeepOriginals(review))
            let save=Call(action:"resolve",owner:session.owner,operation:newID(),title:current.title,review:review.id,
                          choice:"combine",text:merged,base:current.revision,keepOriginals:true)
            await second.perform(save)
            XCTAssertFalse(second.canKeepOriginals(review))
            XCTAssertEqual(second.book.current?.revision,3)
            XCTAssertEqual(second.book.text,merged)
            XCTAssertNil(second.selectedReview)
        case "windowLatest":
            await desk.refresh()
            XCTAssertEqual(desk.book.current?.revision,3)
            XCTAssertEqual(desk.book.text,merged)
            XCTAssertEqual(second.book.text,merged)
            XCTAssertNil(desk.competitor)
            XCTAssertNil(second.competitor)
            try await checkOriginals()
        default:XCTFail("Unrecognized window check")
        }
    }
}

// Reopen this same tablet after the phone edits the reminder.
extension OfflineSessionTests {
    @MainActor private func adjustCalendar(_ desk:Desk,vault:any SessionVault) async throws {
        let files=desk.files
        desk.signIn()
        try await idle(desk)
        XCTAssertNotNil(desk.session)
        XCTAssertEqual(desk.account?.identity,"development")
        XCTAssertFalse(desk.locked)
        let zone=TimeZone(identifier:"Europe/Berlin")!
        let entries=desk.book.events
        XCTAssertEqual(entries.count,4)
        let lecture=try XCTUnwrap(entries.first{$0.repeating})
        XCTAssertEqual(lecture.occurrence(0,in:zone)?.state,.done)
        let skip=try XCTUnwrap(lecture.occurrence(1,in:zone))
        XCTAssertTrue(desk.scheduleEntries([.mark(.skipped,skip)]))
        try await waitForCalendar(desk)
        let next=try XCTUnwrap(desk.book.events.first{$0.id==lecture.id})
        let third=try XCTUnwrap(next.occurrence(2,in:zone))
        var moved=AgendaDraft(next,third,scope:.future)
        moved.value.start.minute=580
        let task=try XCTUnwrap(entries.first{$0.segments.first?.value.title=="Review readings"})
        var changed=AgendaDraft(task,try XCTUnwrap(task.occurrence(0,in:zone)),scope:.series)
        changed.move(to:"2027-03-03",zone:zone)
        XCTAssertTrue(desk.scheduleEntries([moved.command,changed.command]))
        try await waitForCalendar(desk)
        let reviewed=try XCTUnwrap(desk.book.events.first{$0.id==task.id}?.occurrence(0,in:zone))
        let busy=AgendaValue(kind:.busy,title:"Private time",start:reviewed.value.start,minutes:60,fixed:true,private:true)
        XCTAssertTrue(desk.scheduleEntries([.set(busy,space:task.space)]))
        try await waitForCalendar(desk)
        let now=reviewed.when.addingTimeInterval(-900)
        let options=try XCTUnwrap(AgendaOpenings(reviewed,in:desk.book,zone:zone,now:now))
        XCTAssertTrue(options.busy)
        XCTAssertTrue(options.conflicts.isEmpty)
        let later=try XCTUnwrap(options.choices.first{$0.start>reviewed.when})
        XCTAssertTrue(desk.changeAgenda{try options.apply(later,to:&$0,now:now)})
        XCTAssertEqual(desk.book.nextCalendarChange?.call.basis,options.basis)
        let pending=Desk(files:files,vault:vault)
        XCTAssertEqual(pending.book.nextCalendarChange,desk.book.nextCalendarChange)
        await desk.refresh(quiet:true)
        try await waitForCalendar(desk)
        XCTAssertEqual(desk.book.events.first{$0.id==task.id}?.occurrence(0,in:zone)?.when,later.start)
        let again=Desk(files:files,vault:vault)
        XCTAssertEqual(again.book.events,desk.book.events)
        XCTAssertEqual(try vault.session(),again.session)
        XCTAssertEqual(again.book.agenda.planHistory?.count,1)
    }

    @MainActor private func reviewOriginalTime(_ desk:Desk,vault:any SessionVault) async throws {
        XCTAssertNotNil(desk.session)
        XCTAssertEqual(try vault.session(),desk.session)
        XCTAssertEqual(desk.book.agenda.planHistory?.count,1)
        await desk.refresh(quiet:true)
        try await idle(desk)
        let zone=TimeZone(identifier:"Europe/Berlin")!
        let task=try XCTUnwrap(desk.book.events.first{$0.segments.first?.value.title=="Review readings together"})
        let item=try XCTUnwrap(task.occurrence(0,in:zone))
        let preview=try XCTUnwrap(AgendaTimeReturn(item,in:desk.book,zone:zone))
        XCTAssertTrue(preview.changedLeads)
        XCTAssertTrue(preview.overlap)
        XCTAssertEqual(preview.reminders,[try XCTUnwrap(item.value.due?.instant(deadline:true)).addingTimeInterval(-1800)])
        var copy=desk.book
        XCTAssertThrowsError(try preview.apply(to:&copy))
        XCTAssertNil(copy.nextCalendarChange)
        XCTAssertTrue(desk.changeAgenda{try preview.apply(to:&$0,acceptOverlap:true)})
        XCTAssertEqual(desk.book.nextCalendarChange?.call.basis,preview.basis)
        await desk.refresh(quiet:true)
        try await waitForCalendar(desk)
        XCTAssertNil(desk.book.nextCalendarChange)
        await desk.signOut()
        XCTAssertNil(try vault.session())
    }
}

extension OfflineSessionTests {
    // The relay isolates only the invented phone and drops the first
    // transfer receipt after the service has accepted the new controller.
    @MainActor private func runTimerStage(_ desk:Desk,_ stage:String) async throws {
        let first="Mark the water line"
        let question="Does this mark refer to last week?"
        let localNext="Check the dated photograph"
        let finalNext="Write the summary"
        @MainActor func settle()async throws {
            try await idle(desk)
            if !desk.book.focus.waiting.isEmpty {await desk.refresh()}
            XCTAssertTrue(desk.book.focus.waiting.isEmpty)
            XCTAssertNil(desk.book.heldFocus)
            XCTAssertTrue(desk.stored)
        }
        if stage=="timerReceiver" {
            desk.signIn()
            try await idle(desk)
            XCTAssertNotNil(desk.session)
            return
        }
        if stage=="timerOffer" {
            desk.edit(title:"River marker",text:"Look at the base of the bridge.")
            desk.signIn()
            try await idle(desk)
            await desk.confirmEntrance(copy:true)
            await desk.save()
            let note=try XCTUnwrap(desk.book.current)
            let task=AgendaValue(kind:.task,title:"Check reading",start:AgendaStamp(Date(),zone:.current),note:note.id)
            XCTAssertTrue(desk.scheduleEntries([.set(task,space:note.space)]))
            try await waitForCalendar(desk)
            let occurrence=try XCTUnwrap(desk.book.events.first?.occurrence(0,in:.current))
            XCTAssertTrue(desk.focusControl(.init(kind:.start,program:occurrence.focusProgram)))
            try await settle()
            XCTAssertTrue(desk.focusControl(.init(kind:.checkpoint,progress:first,next:"Measure again")))
            try await settle()
            XCTAssertEqual(desk.book.timer?.checkpoints?.map(\.progress),[first])
            let pad=try XCTUnwrap(desk.account?.devices.first{$0.label=="iPad"})
            XCTAssertTrue(desk.focusControl(.init(kind:.offer,to:pad.id)))
            try await settle()
            let timer=try XCTUnwrap(desk.book.timer)
            XCTAssertEqual(timer.device,desk.account?.device)
            XCTAssertEqual(timer.offer?.to,pad.id)
            desk.typeInFocus(timer,progress:question,next:localNext)
            XCTAssertEqual(desk.book.editingFocus(timer)?.progress,question)
            return
        }
        XCTAssertNotNil(desk.session)
        switch stage {
        case "timerAccept":
            await desk.refresh()
            let timer=try XCTUnwrap(desk.book.timer)
            XCTAssertNotEqual(timer.device,desk.account?.device)
            XCTAssertEqual(timer.offer?.to,desk.account?.device)
            XCTAssertEqual(timer.progress,first)
            XCTAssertTrue(desk.focusControl(.init(kind:.accept)))
            try await idle(desk)
            XCTAssertEqual(desk.book.timer?.device,timer.device)
            XCTAssertEqual(desk.book.focus.waiting.first?.call.command.kind,.accept)
            XCTAssertTrue(desk.offline)
        case "timerWriteOffline":
            let timer=try XCTUnwrap(desk.book.timer)
            let draft=try XCTUnwrap(desk.book.editingFocus(timer))
            XCTAssertEqual(draft.progress,question)
            XCTAssertTrue(desk.focusControl(.init(kind:.pause)))
            try await idle(desk)
            XCTAssertTrue(desk.offline)
            XCTAssertTrue(desk.focusControl(.init(kind:.checkpoint,progress:draft.progress,next:draft.next)))
            try await idle(desk)
            XCTAssertEqual(desk.book.focus.waiting.map(\.call.command.kind),[.pause,.checkpoint])
            XCTAssertEqual(desk.book.timer?.paused,true)
            XCTAssertEqual(desk.book.timer?.checkpoints?.last?.next,localNext)
        case "timerFinish":
            XCTAssertEqual(desk.book.focus.waiting.first?.call.command.kind,.accept)
            await desk.refresh()
            try await settle()
            let timer=try XCTUnwrap(desk.book.timer)
            XCTAssertEqual(timer.device,desk.account?.device)
            XCTAssertEqual(timer.checkpoints?.map(\.progress),[first])
            XCTAssertNil(desk.book.editingFocus(timer))
            XCTAssertTrue(desk.focusControl(.init(kind:.checkpoint,progress:"Found the scale",next:"Test the reading")))
            try await settle()
            XCTAssertTrue(desk.focusControl(.init(kind:.finish,progress:"Reading verified",next:finalNext)))
            try await settle()
            XCTAssertNil(desk.book.timer)
            let final=try XCTUnwrap(desk.book.focusHistory.first)
            XCTAssertEqual(final.intervals.count,1)
            XCTAssertGreaterThan(final.workTime,0)
            XCTAssertEqual(final.restTime,0)
            print("CARRY_SAMPLE focused \(final.workTime)")
        case "timerReview":
            XCTAssertEqual(desk.book.focus.waiting.count,2)
            await desk.refresh()
            try await settle()
            XCTAssertNil(desk.book.timer)
            let final=try XCTUnwrap(desk.book.focusHistory.first)
            XCTAssertEqual(final.next,finalNext)
            XCTAssertEqual(final.checkpoints?.map(\.progress),[first,"Found the scale"])
            XCTAssertEqual(final.log.suffix(2).map(\.kind),["late-pause","late-checkpoint"])
            XCTAssertEqual(final.intervals.count,1)
            XCTAssertGreaterThan(final.workTime,0)
            XCTAssertEqual(final.restTime,0)
            print("CARRY_SAMPLE focused \(final.workTime)")
            XCTAssertEqual(desk.book.separateFocusNotes.count,1)
            let recovered=try XCTUnwrap(desk.book.separateFocusNotes.first)
            XCTAssertTrue(recovered.late)
            XCTAssertEqual(recovered.progress,question)
            XCTAssertEqual(recovered.next,localNext)
            let review=try XCTUnwrap(desk.book.nextStepProposal(recovered))
            XCTAssertNil(review.task.progress)
            XCTAssertTrue(desk.keepNextStep(review))
            try await waitForCalendar(desk)
            XCTAssertFalse(desk.keepNextStep(review))
            XCTAssertEqual(desk.book.separateFocusNotes,[recovered])
            await desk.signOut()
        case "timerCheck":
            await desk.refresh()
            XCTAssertNil(desk.book.timer)
            XCTAssertEqual(desk.book.focusHistory.count,1)
            let final=try XCTUnwrap(desk.book.focusHistory.first)
            XCTAssertTrue(final.finished)
            XCTAssertEqual(final.next,finalNext)
            XCTAssertEqual(final.log.filter{$0.kind=="accept"}.count,1)
            XCTAssertEqual(final.intervals.count,1)
            XCTAssertGreaterThan(final.workTime,0)
            XCTAssertEqual(final.restTime,0)
            print("CARRY_SAMPLE focused \(final.workTime)")
            XCTAssertTrue(desk.book.separateFocusNotes.isEmpty)
            let task=try XCTUnwrap(desk.book.focusTask(final.program))
            XCTAssertEqual(task.state,.open)
            XCTAssertEqual(task.progress?.next,localNext)
            XCTAssertEqual(desk.book.note(final.program.note)?.title,"River marker")
            await desk.signOut()
        default:XCTFail("Unexpected timer stage")
        }
    }
}
