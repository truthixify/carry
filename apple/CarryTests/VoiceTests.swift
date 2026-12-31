import XCTest
@testable import Carry

final class VoiceTests:XCTestCase {
    let owner=newID(),space=newID(),block=newID(),device=newID(),note=newID()
    let original="We counted forty responses."
    func account(_ revision:Int=1)->Account {
        let passage=Note(id:note,space:space,title:"Findings",blocks:[
            ["kind":.string("text"),"id":.string(block),"text":.string(original)]],
            revision:revision,updatedAt:1,updatedBy:"iPhone",device:device)
        return Account(version:1,owner:owner,name:"Researcher",device:device,identity:"development",cursor:"c",
            devices:[],spaces:[Space(id:space,title:"Fieldwork")],notes:[passage],reviews:[],worker:Worker(status:"disabled",checkedAt:nil))
    }
    func draft()throws->VoiceDraft {
        let a=account()
        let item=try XCTUnwrap(ShortItem(account:a,note:a.notes[0],block:block,format:.explanation,prompt:"How many?",seconds:60))
        return try VoiceDraft(item,in:Notebook(account:a))
    }
    func testDeviceLanguageNeverFallsBackToAnUnrequestedCloudLanguage() {
        let arabic=Locale(identifier:"ar_SA")
        let french=Locale(identifier:"fr_CA")
        XCTAssertEqual(SpeechLanguage.local("multi",system:arabic),arabic)
        XCTAssertEqual(SpeechLanguage.local("system",system:french),french)
        XCTAssertEqual(SpeechLanguage.local("es",system:arabic).language.languageCode?.identifier,"es")
        XCTAssertEqual(SpeechLanguage.service("system",system:french),"fr")
        XCTAssertNil(SpeechLanguage.service("system",system:arabic))
        XCTAssertNil(SpeechLanguage.service("unknown",system:french))
        XCTAssertEqual(SpeechLanguage.service("multi",system:arabic),"multi")
        var profile=AccountPreferences.device()
        profile.transcription="nl"
        profile.responseLanguage="fr"
        profile.systemLanguage=false
        profile.language="ar"
        XCTAssertEqual(profile.speechLocale.language.languageCode?.identifier,"nl")
        XCTAssertEqual(profile.replies.language,"fr")
        XCTAssertEqual(profile.direction,.rightToLeft)
    }
    func testManualCorrectionOriginalWordTimeAndReviewStaySeparate()throws {
        var d=try draft(),book=Notebook(account:account())
        let key=newID()
        d.turn.recording=key
        try d.addLine(VoiceLine(text:"Thirty at",by:"On this device",at:1,parts:[.init(words:"at",at:0.45,length:0.2,confidence:0.22)],delay:0.4,recording:key))
        d.turn.response="Thirty-eight."
        try d.addLine(VoiceLine(text:d.words,by:"My correction",at:2))
        d.turn.rewrite="We counted 38 responses."
        book.voiceDrafts=[d]
        let saved=try JSONDecoder().decode(Notebook.self,from:JSONEncoder().encode(book))
        XCTAssertTrue(saved.validVoices)
        let kept=try XCTUnwrap(saved.voice(d.id))
        XCTAssertEqual(kept.lines[0].uncertain.first?.at,0.45)
        XCTAssertEqual(kept.lines[1].text,"Thirty-eight.")
        XCTAssertEqual(kept.item.source,original)
        let review=try kept.proposal(in:saved,linked:nil)
        let proposal=try XCTUnwrap(review.command["proposal"]?.object)
        XCTAssertEqual(proposal["effect"]?.object["text"],.string("We counted 38 responses."))
        XCTAssertEqual(proposal["answer"]?.object["response"],.string("Thirty-eight."))
        XCTAssertFalse(String(decoding:try JSONEncoder().encode(review),as:UTF8.self).contains(key))
        d.pending=review
        XCTAssertEqual(try d.proposal(in:saved,linked:nil),review)
        XCTAssertFalse(d.canEdit)
    }
    func testRejectsStaleSourceWrongAccountMissingRemoteAndChangedAudio()throws {
        var d=try draft()
        let book=Notebook(account:account()),changed=Notebook(account:account(2))
        d.turn.response="Thirty-eight."
        XCTAssertThrowsError(try d.proposal(in:changed,linked:nil))
        var other=Notebook()
        other.voiceDrafts=[d]
        XCTAssertFalse(other.validVoices)
        XCTAssertNil(other.voice(d.id))
        d.turn.recording=newID()
        let bytes=Data([0,1,3,4,5])
        for unsupported in ["system","ar","unknown"] {
            d.submission=VoiceSubmit(operation:newID(),language:unsupported,sha256:VoiceDraft.digest(bytes),days:7)
            XCTAssertThrowsError(try d.upload(bytes,in:book))
        }
        d.submission=VoiceSubmit(operation:newID(),language:"en",sha256:VoiceDraft.digest(bytes),days:7)
        let first=try d.upload(bytes,in:book)
        XCTAssertEqual(first.command,try d.upload(bytes,in:book).command)
        XCTAssertThrowsError(try d.upload(bytes+Data([7]),in:book))
        XCTAssertThrowsError(try d.upload(bytes,in:changed))
        d.remoteEdition=1
        XCTAssertThrowsError(try d.proposal(in:book,linked:nil))
        let fake=VoiceResponse(turn:nil,data:bytes.base64EncodedString(),sha256:"bad",operation:nil,deleted:nil)
        XCTAssertThrowsError(try fake.verifiedAudio(false))
    }
    func testClipBasedTurnStopsOnSilencePauseLimitAndSpokenRequest() {
        var gate=VoiceGate(limit:40)
        XCTAssertEqual(gate.observe(seconds:0,power:-76),.listening)
        XCTAssertEqual(gate.observe(seconds:0.3,power:-20),.listening)
        XCTAssertEqual(gate.observe(seconds:1.2,power:-95),.listening)
        XCTAssertEqual(gate.observe(seconds:1.9,power:-95),.answer)
        gate=VoiceGate(limit:8.1)
        XCTAssertEqual(gate.observe(seconds:8,power:-68),.silence)
        XCTAssertEqual(gate.observe(seconds:8.1,power:-12),.finished)
        gate=VoiceGate(limit:31)
        XCTAssertEqual(gate.observe(seconds:30,power:-14),.answer)
        XCTAssertTrue(VoiceGate.stop("Stop, Carry!"))
        XCTAssertFalse(VoiceGate.stop("We stopped by the river."))
    }
    @MainActor func testInterruptedRecordingIsSeparatedFromOtherIntakeAndOtherAccount()throws {
        let root=FileManager.default.temporaryDirectory.appending(path:newID())
        defer {try? FileManager.default.removeItem(at:root)}
        let inbox=DeviceInbox(session:nil,root:root,voice:true),regular=DeviceInbox(session:nil,root:root)
        try inbox.prepare()
        let key=newID(),clip=inbox.folder.appending(path:key+".m4a")
        try Data([0,1,2]).write(to:clip)
        XCTAssertEqual(inbox.shortRecording(key),clip)
        XCTAssertNil(regular.shortRecording(key))
        XCTAssertNil(inbox.shortRecording("../"+key))
        XCTAssertTrue(try regular.recordings().isEmpty)
        let engine=AnswerAudio()
        engine.stop()
        XCTAssertFalse(engine.occupied)
        XCTAssertTrue(FileManager.default.fileExists(atPath:clip.path))
    }
}
