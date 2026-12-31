#if !targetEnvironment(simulator) || !DEBUG || !CARRY_RECOVERY
#error("Spare Five recovery uses the isolated service and invented notes.")
#endif
import XCTest
import AVFAudio
@testable import Carry

extension OfflineSessionTests {
    private var prompt:String {"Why use the west bank?"}
    private var response:String {"The marker is visible from there."}
    private var proposal:String {original+" "+response}

    // Real AAC in the device inbox. Silence exercises filing and recovery,
    // without requesting microphone access or claiming speech verification.
    private func silentAnswer(_ inbox:DeviceInbox)throws->String {
        try inbox.prepare()
        let id=newID(),url=inbox.folder.appending(path:id+".m4a")
        let file=try AVAudioFile(forWriting:url,settings:[AVFormatIDKey:Int(kAudioFormatMPEG4AAC),
            AVSampleRateKey:44100,AVNumberOfChannelsKey:1,AVEncoderBitRateKey:64000])
        let data=try XCTUnwrap(AVAudioPCMBuffer(pcmFormat:file.processingFormat,frameCapacity:22050))
        data.frameLength=22050
        data.floatChannelData?[0].initialize(repeating:0,count:22050)
        try file.write(from:data)
        return id
    }

    @MainActor private func question(_ desk:Desk,_ note:Note)async throws->Discussion {
        let request=SharedTarget(space:note.space,note:note.id).call(desk.book.owner)
        let room=await desk.readShared(request)?.room
        let page=try XCTUnwrap(room?.selected)
        XCTAssertEqual(page.id,note.id)
        XCTAssertEqual(page.threads.count,1)
        let thread=try XCTUnwrap(page.threads.first)
        XCTAssertEqual(thread.messages.count,1)
        XCTAssertEqual(thread.messages.first?.current,prompt)
        XCTAssertFalse(thread.resolved)
        return thread
    }

    @MainActor func runAnswerStage(_ desk:Desk,_ stage:String)async throws {
        switch stage {
        case "shortQuestion":
            desk.edit(title:"Bank survey",text:original)
            desk.signIn()
            try await idle(desk)
            await desk.confirmEntrance(copy:true)
            await desk.save()
            let note=try XCTUnwrap(desk.book.current)
            let block=try XCTUnwrap(note.textBlock()?.id)
            let anchor:SectionBlock=["block":.string(block),"revision":.int(note.revision),
                "start":.int(0),"end":.int(7),"quote":.string("A river")]
            let command=SharedTarget(space:note.space,note:note.id).command("question",[
                "anchor":.object(anchor),"text":.string(prompt),"publish":.bool(false)])
            let created=await desk.collaborate(command)
            XCTAssertTrue(created)
            let thread=try await question(desk,note)
            desk.prepareQuestion(thread,try XCTUnwrap(thread.messages.first),note:note.id)
            let account=try XCTUnwrap(desk.account)
            let smaller=try XCTUnwrap(ShortItem(account:account,note:note,block:block,format:.explanation,
                                                prompt:"Which way is west?",seconds:60))
            XCTAssertTrue(desk.changeBook{book in
                book.spare.items.append(smaller)
                try book.planShortWork(.init(minutes:7,input:.voice,selected:[note.space]))
            })
            let run=try XCTUnwrap(desk.book.spare.active)
            XCTAssertEqual(run.turns.count,2)
            XCTAssertEqual(run.turns.first?.item.question?["id"],.string(thread.id))
            XCTAssertEqual(run.request.input,.voice)
        case "shortDraft":
            await desk.refresh()
            XCTAssertTrue(desk.offline)
            let run=try XCTUnwrap(desk.book.spare.active)
            let item=try XCTUnwrap(run.turns.first)
            let clip=try silentAnswer(desk.shortInbox)
            XCTAssertTrue(desk.editShortWork(item.id,session:run.id){$0.recording=clip})
            XCTAssertEqual(try desk.attachedAnswers(),[clip])
            XCTAssertTrue(desk.changeBook{book in
                book.spare.runs[0].request.input = .type
                try book.spare.runs[0].shorten(to:120)
            })
            XCTAssertTrue(desk.editShortWork(item.id,session:run.id){$0.response=response;$0.rewrite=proposal})
            let options=try XCTUnwrap(desk.book.spare.active).alternatives(in:desk.book,offline:true)
            XCTAssertEqual(options.count,1)
            let other=try XCTUnwrap(options.first)
            XCTAssertTrue(desk.changeBook{try $0.chooseShortWork(other,offline:true)})
            XCTAssertFalse(desk.editShortWork(item.id,session:run.id){$0.response="Wrong task"})
            XCTAssertTrue(desk.changeBook{book in
                book.spare.runs[0].complete(.skipped)
                book.spare.runs[0].complete(.skipped)
            })
            XCTAssertNil(desk.book.spare.active)
            XCTAssertTrue(desk.book.spare.pending.isEmpty)
            XCTAssertTrue(desk.book.clips.isEmpty)
        case "shortResume":
            await desk.refresh()
            XCTAssertTrue(desk.offline)
            let run=try XCTUnwrap(desk.book.spare.runs.first)
            let turn=try XCTUnwrap(run.turns.first{$0.item.prompt==prompt})
            let key=try XCTUnwrap(turn.recording)
            let audio=try XCTUnwrap(desk.shortInbox.shortRecording(key))
            XCTAssertEqual(try AVAudioPlayer(contentsOf:audio).duration,0.5,accuracy:0.08)
            let request=try XCTUnwrap(desk.book.savedShortDraft(session:run.id,item:turn.id))
            XCTAssertTrue(desk.changeBook{try $0.resumeShortDraft(request)})
            let resumed=try XCTUnwrap(desk.book.spare.active)
            XCTAssertEqual(resumed.turns.count,1)
            XCTAssertEqual(resumed.turns.first?.response,response)
            XCTAssertEqual(resumed.turns.first?.rewrite,proposal)
            XCTAssertEqual(resumed.request.input,.type)
            XCTAssertFalse(desk.editShortWork(turn.id,session:run.id){$0.response="Stale transcript"})
            desk.shortAnswer(turn.id,session:run.id,includeRecording:true)
            XCTAssertTrue(desk.book.clips.isEmpty)
            desk.shortAnswer(turn.id,session:resumed.id,includeRecording:true)
            try await idle(desk)
            XCTAssertNil(desk.book.spare.active)
            XCTAssertEqual(desk.book.spare.pending.count,1)
            XCTAssertEqual(desk.book.clips.count,1)
            XCTAssertEqual(desk.book.clips.first?.id,desk.book.spare.pending.first?.clip)
            XCTAssertTrue(desk.stored)
        case "shortLost":
            XCTAssertEqual(desk.book.clips.count,1)
            await desk.refresh()
            try await idle(desk)
            XCTAssertTrue(desk.book.clips.isEmpty)
            XCTAssertEqual(desk.book.spare.pending.count,1)
            XCTAssertNil(desk.book.spare.pending.first?.problem)
        case "shortSent":
            await desk.refresh()
            try await idle(desk)
            XCTAssertTrue(desk.book.spare.pending.isEmpty)
            XCTAssertTrue(desk.book.clips.isEmpty)
            XCTAssertEqual(desk.book.spare.runs.first?.turns.first?.result,.submitted)
            XCTAssertEqual(desk.decisions.count,1)
            XCTAssertEqual(desk.book.spare.runs.first?.turns.first?.decision,desk.decisions.first?.id)
        case "shortReview","shortDeclined":
            let reviewing=stage=="shortReview"
            if reviewing {desk.signIn();try await idle(desk)} else {await desk.refresh()}
            let note=try XCTUnwrap(desk.account?.notes.first{$0.title=="Bank survey"})
            let thread=try await question(desk,note)
            let decision=try XCTUnwrap(desk.decisions.first)
            XCTAssertEqual(desk.decisions.count,1)
            let answer=try XCTUnwrap(decision.proposal["answer"]?.object)
            XCTAssertEqual(decision.state,reviewing ? "open":"declined")
            XCTAssertEqual(decision.target["note"],.string(note.id))
            XCTAssertEqual(decision.target["revision"],.int(1))
            XCTAssertEqual(decision.effect.bodyText,proposal)
            XCTAssertEqual(answer["response"],.string(response))
            XCTAssertEqual(answer["thread"]?.object["id"],.string(thread.id))
            XCTAssertEqual(answer["thread"]?.object["message"]?.string,thread.messages.first?.id)
            let captures=try XCTUnwrap(desk.account?.library?.captures)
            XCTAssertEqual(captures.count,1)
            let capture=try XCTUnwrap(captures.first)
            XCTAssertEqual(capture.id,answer["clip"]?.string)
            XCTAssertEqual(capture.space,note.space)
            XCTAssertEqual(capture.kind,"audio")
            XCTAssertEqual(note.textBlock()?.text,original)
            if reviewing {
                XCTAssertTrue(desk.book.spare.runs.isEmpty)
                let declined=await desk.decide(decision.space,decision.command("reject"))
                XCTAssertTrue(declined)
            } else {
                let saved=try XCTUnwrap(desk.book.spare.runs.first?.turns.first)
                XCTAssertEqual(saved.response,response)
                XCTAssertNotNil(desk.shortInbox.shortRecording(saved.recording))
                XCTAssertEqual(try desk.attachedAnswers().count,1)
            }
            await desk.signOut()
        default:XCTFail("Unexpected answer stage")
        }
    }
}
