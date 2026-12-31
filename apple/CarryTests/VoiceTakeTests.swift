import XCTest
@testable import Carry

extension VoiceTests {
    func testRetakeKeepsFirstAudioAndCorrectionsUntilAnExplicitSelection()throws {
        var v=try draft(),book=Notebook(account:account())
        book.voiceDrafts=[v]
        let a=newID(),b=newID()
        XCTAssertTrue(v.allowsCapture(in:book,retake:false))
        try v.attachTake(a,retake:false)
        try v.addLine(VoiceLine(text:"Forty",by:"On this device",at:1,recording:a))
        v.turn.response="Thirty-eight."
        v.turn.rewrite="Counted 38."
        book.voiceDrafts=[v]
        XCTAssertTrue(v.allowsCapture(in:book,retake:true))
        XCTAssertThrowsError(try v.attachTake(a,retake:true))
        try v.attachTake(b,retake:true)
        XCTAssertEqual(v.turn.recording,a)
        XCTAssertThrowsError(try v.attachTake(newID(),retake:true))
        book.voiceDrafts=[v]
        XCTAssertFalse(v.allowsCapture(in:book,retake:true))
        try v.selectOtherTake()
        XCTAssertEqual(v.takes,[b,a])
        XCTAssertEqual(v.lines.first?.recording,a)
        XCTAssertEqual(v.turn.response,"Thirty-eight.")
        XCTAssertEqual(v.turn.rewrite,"Counted 38.")
        book.voiceDrafts=[v]
        let reopened=try JSONDecoder().decode(Notebook.self,from:JSONEncoder().encode(book))
        XCTAssertEqual(reopened.voice(v.id),v)
        var stale=reopened
        stale.account=account(2)
        try v.detachTake(a)
        stale.voiceDrafts=[v]
        XCTAssertFalse(v.allowsCapture(in:stale,retake:true))
        XCTAssertThrowsError(try v.proposal(in:stale,linked:nil))
    }
    func testReviewedClipFrozenForUploadNeverIncludesAnotherTake()throws {
        var v=try draft()
        let a=Data("First".utf8),b=Data("Second".utf8)
        try v.attachTake(newID(),retake:false)
        try v.attachTake(newID(),retake:true)
        v.submission=VoiceSubmit(operation:newID(),language:"en",sha256:VoiceDraft.digest(a),days:1)
        XCTAssertThrowsError(try v.selectOtherTake())
        XCTAssertThrowsError(try v.detachTake(v.otherTake!))
        var book=Notebook(account:account())
        book.voiceDrafts=[v]
        XCTAssertThrowsError(try v.upload(b,in:book))
        let command=try v.upload(a,in:book).command
        XCTAssertEqual(command["clip"]?.object["data"]?.string,a.base64EncodedString())
        let request=try JSONEncoder().encode(command)
        for key in v.takes {XCTAssertNil(request.range(of:Data(key.utf8)))}
        var tampered=v
        tampered.otherTake=tampered.turn.recording
        book.voiceDrafts=[tampered]
        XCTAssertFalse(book.validVoices)
        tampered.otherTake="../../different"
        book.voiceDrafts=[tampered]
        XCTAssertFalse(book.validVoices)
    }
    private struct ClipVault:SessionVault {
        var login:Session
        func session()throws->Session? {login}
        func replace(with session:Session?)throws {XCTFail("Taking a recording must keep the same account")}
    }
    @MainActor func testRetakeDeletionRechecksWindowAttachmentsAndSurvivesRelaunch()throws {
        let files=DeviceStore(directory:URL.temporaryDirectory.appending(path:newID()))
        defer {try? FileManager.default.removeItem(at:files.directory)}
        let login=Session(owner:owner,origin:Service.defaultOrigin,token:newID())
        let vault=ClipVault(login:login)
        try files.remember(.account)
        let inbox=DeviceInbox(session:login,root:files.directory,voice:true)
        try inbox.prepare()
        let a=newID(),b=newID()
        let first=inbox.folder.appending(path:a+".m4a"),second=inbox.folder.appending(path:b+".m4a")
        try Data([1,2,3]).write(to:first);try Data([4,5,6]).write(to:second)
        var v=try draft()
        try v.attachTake(a,retake:false)
        var book=Notebook(account:account())
        book.voiceDrafts=[v]
        let other=files.atWindow(UUID())
        try other.write(book,session:login)
        try files.write(book,session:login)
        let desk=Desk(files:files,vault:vault)
        XCTAssertEqual(try desk.recoveredVoiceClips(),[second])
        XCTAssertTrue(desk.editVoice(v.id){try $0.attachTake(b,retake:true)})
        XCTAssertFalse(desk.deleteVoiceHere(v))
        XCTAssertThrowsError(try desk.removeRecoveredVoice(second))
        XCTAssertTrue(try desk.recoveredVoiceClips().isEmpty)
        v=try XCTUnwrap(desk.book.voice(v.id))
        XCTAssertTrue(desk.chooseOtherTake(v))
        XCTAssertFalse(desk.removeVoiceTake(v,key:a))
        let opened=Desk(files:files,vault:vault)
        let after=try XCTUnwrap(opened.book.voice(v.id))
        XCTAssertEqual(after.takes,[b,a])
        XCTAssertTrue(opened.removeVoiceTake(after,key:a))
        XCTAssertEqual(try Data(contentsOf:first),Data([1,2,3]))
        XCTAssertTrue(try opened.recoveredVoiceClips().isEmpty)
        XCTAssertTrue(opened.deleteVoiceHere(try XCTUnwrap(opened.book.voice(v.id))))
        XCTAssertFalse(FileManager.default.fileExists(atPath:second.path))
        XCTAssertEqual(try Data(contentsOf:first),Data([1,2,3]))
        XCTAssertTrue(try files.read(login).voiceDrafts.isEmpty)
        XCTAssertEqual(try other.read(login).voice(v.id)?.takes,[a])
    }
    func testLocalizedStopCommandsNeedTheWholePhrase() {
        for stop in ["Stop, Carry!","Arrête la session.","Stopp","¡Detener!","Fermati","Parar","Sessie stoppen","توقف"] {
            XCTAssertTrue(VoiceGate.stop(stop),stop)
        }
        for answer in ["A stop on the road.","They did not stop.","La session se termine demain.","Unstoppable","توقف القطار"] {
            XCTAssertFalse(VoiceGate.stop(answer),answer)
        }
    }
}
