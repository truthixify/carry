import XCTest
@testable import Carry

// Only the Keychain boundary is isolated. Exercise the same startup,
// account selection and protected on-disk notebook paths as the app.
private final class TestVault:SessionVault {
    private var bytes:Data?
    private(set) var reads=0
    func session() throws ->Session? {
        reads+=1
        return try bytes.map {try JSONDecoder().decode(Session.self,from:$0)}
    }
    func replace(with session:Session?) throws {
        bytes=try session.map {try JSONEncoder().encode($0)}
    }
}

final class SignInTests:XCTestCase {
    private let origin="https://sync.example.invalid"
    private func reply(_ owner:String,hint:String="reeds@example.invalid")->Reply {
        let device=newID()
        let user=Account(version:1,owner:owner,name:"Test reader",device:device,identity:"workos",cursor:"1",
            devices:[Device(id:device,label:"iPad",seen:1)],spaces:[],notes:[],reviews:[],worker:Worker(status:"disabled",checkedAt:nil))
        var r=Reply()
        r.data=user
        r.token=String(repeating:"x",count:43)
        r.sessionExpiresAt=Int64(Date.now.addingTimeInterval(3600).timeIntervalSince1970*1000)
        r.accountHint=hint
        return r
    }
    private func entered(_ response:Reply,source:Write?=nil,previous:PreviousSignIn?=nil)throws->AccountEntrance {
        try AccountEntrance(response,origin:origin,label:"iPad",source:source,previous:previous)
    }

    func testSingleHostedSignInUsesFreshDeviceProofAndNoProviderPicker() throws {
        for label in ["iPhone","iPad"] {
            let first=try HostedRequest(origin:origin,label:label,scheme:"carrynotes-dev")
            let retry=try HostedRequest(origin:origin,label:label,scheme:"carrynotes-dev")
            XCTAssertNotEqual(first.state,retry.state)
            XCTAssertNotEqual(first.proof.challenge,retry.proof.challenge)
            XCTAssertNotEqual(first.proof.challenge,first.proof.verifier)
            let url=try XCTUnwrap(URLComponents(url:first.url,resolvingAgainstBaseURL:false))
            let fields=try XCTUnwrap(url.queryItems)
            XCTAssertEqual(url.path,"/auth/start")
            XCTAssertEqual(fields.map(\.name).sorted(),["appState","challenge","client"])
            XCTAssertEqual(fields.first(where:{$0.name=="client"})?.value,label)
            XCTAssertEqual(fields.first(where:{$0.name=="challenge"})?.value,first.proof.challenge)
            XCTAssertEqual(fields.first(where:{$0.name=="appState"})?.value,first.state)
            XCTAssertFalse(first.url.absoluteString.contains(first.proof.verifier))
            let stale=try XCTUnwrap(URL(string:"carrynotes-dev://signin?state=\(first.state)&ticket=\(first.proof.challenge)"))
            XCTAssertThrowsError(try SignInLink.ticket(from:stale,scheme:retry.scheme,state:retry.state))
        }
        XCTAssertThrowsError(try HostedRequest(origin:origin,label:"Web",scheme:"carrynotes-dev"))
        XCTAssertThrowsError(try HostedRequest(origin:origin,label:"iPhone",scheme:""))
        XCTAssertThrowsError(try SignInLink.start(origin:origin,label:"iPad",challenge:"short",state:"bad"))
    }

    func testRejectsWrongDeviceExpiredSessionAndMalformedToken() throws {
        let result=reply(newID())
        XCTAssertThrowsError(try AccountEntrance(result,origin:origin,label:"iPhone",source:nil,previous:nil))
        var expired=result
        expired.sessionExpiresAt=1
        XCTAssertThrowsError(try entered(expired))
        var invalid=result
        invalid.token="not-a-session"
        XCTAssertThrowsError(try entered(invalid))
        let accepted=try entered(result)
        XCTAssertFalse(accepted.session.expired)
        let old=try JSONEncoder().encode(["owner":accepted.session.owner,"origin":origin,"token":accepted.session.token])
        let legacy=try JSONDecoder().decode(Session.self,from:old)
        XCTAssertNil(legacy.expiresAt)
        XCTAssertFalse(legacy.expired)
        XCTAssertEqual(legacy.fileKey,accepted.session.fileKey)
    }

    func testOneNativeMethodOneBoundReturn() throws {
        let state=try DeviceProof().verifier,key=String(repeating:"a",count:43)
        func ticket(_ url:String)throws->String {
            try SignInLink.ticket(from:XCTUnwrap(URL(string:url)),scheme:"carrynotes-dev",state:state)
        }
        let base="carrynotes-dev://signin?state=\(state)"
        let success=base+"&ticket="+key
        XCTAssertEqual(try ticket(success),key)
        for malformed in [success+"&ticket="+key,success+"&state=other",success+"&error=cancelled",
            "carrynotes://signin?state=\(state)&ticket="+key,
            "carrynotes-dev://signin/other?state=\(state)&ticket="+key,
            "carrynotes-dev://signin?state=unknown&ticket="+key,base+"&ticket=x"] {
            XCTAssertThrowsError(try ticket(malformed))
        }
        XCTAssertThrowsError(try ticket(base+"&error=cancelled")){error in
            guard case CarryIssue.cancelled=error else {return XCTFail("Expected cancellation")}
        }
        XCTAssertThrowsError(try ticket(base+"&error=verify")){error in
            XCTAssertTrue(error.localizedDescription.contains("Verify your email"))
        }
    }

    func testInstallationMarkerHonorsTheOlderPrivacyChoiceAndClearsAnyInheritedSession()throws {
        let root=URL.temporaryDirectory.appending(path:newID())
        let suite="carry-startup-"+newID()
        let prefs=try XCTUnwrap(UserDefaults(suiteName:suite))
        defer {prefs.removePersistentDomain(forName:suite);try? FileManager.default.removeItem(at:root)}
        let fresh=DeviceStore(directory:root.appending(path:"fresh"))
        let prior=DeviceStore(directory:root.appending(path:"prior"))
        let vault=TestVault()
        let carry=Session(owner:newID(),origin:origin,token:"local example")
        try vault.replace(with:carry)
        prefs.set(true,forKey:"CarryInstalled")
        prefs.set(true,forKey:"CarryPrivacy")
        XCTAssertEqual(try prior.openingEntry(vault:vault,legacy:prefs),.locked)
        XCTAssertEqual(vault.reads,0)
        prefs.set(false,forKey:"CarryPrivacy")
        XCTAssertEqual(try prior.openingEntry(vault:vault,legacy:prefs),.locked)
        XCTAssertEqual(vault.reads,0)
        XCTAssertEqual(try vault.session(),carry)
        prefs.set(false,forKey:"CarryInstalled")
        XCTAssertEqual(try fresh.openingEntry(vault:vault,legacy:prefs),.local)
        XCTAssertNil(try vault.session())
    }

    @MainActor func testSessionRelaunchReopensTheRightNotebookWithoutChangingTheGuest() async throws {
        let folder=URL.temporaryDirectory.appending(path:newID())
        defer {try? FileManager.default.removeItem(at:folder)}
        let files=DeviceStore(directory:folder)
        var guest=Notebook()
        guest.add(title:"Waves",text:"Before sign-in")
        try files.write(guest,session:nil)
        let pending=try AccountEntrance(reply(newID()),origin:Service.defaultOrigin,label:"iPad",
                                        source:guest.local?.write,previous:nil)
        let accepted=try pending.opening(Notebook(),current:pending.account,guest:guest,copy:true)
        try files.write(accepted,session:pending.session)
        try files.remember(.account)
        let vault=TestVault()
        try vault.replace(with:pending.session)
        let desk=Desk(files:DeviceStore(directory:folder),vault:vault)
        XCTAssertEqual(vault.reads,1)
        XCTAssertEqual(desk.session,pending.session)
        XCTAssertFalse(desk.locked)
        XCTAssertFalse(desk.signingInHere)
        XCTAssertNil(desk.entrance)
        XCTAssertNil(desk.panel)
        XCTAssertTrue(desk.showLibrary)
        XCTAssertEqual(desk.landing,.notes)
        XCTAssertEqual(desk.notesBrowser,NotesBrowser())
        XCTAssertEqual(desk.book.selected,accepted.selected)
        XCTAssertEqual(desk.account?.device,pending.account.device)
        XCTAssertEqual(desk.book.text,"Before sign-in")
        XCTAssertEqual(try files.read(nil).selected,guest.selected)
        XCTAssertEqual(try files.read(nil).text,"Before sign-in")
        XCTAssertNil(try files.read(Session(owner:newID(),origin:Service.defaultOrigin,token:pending.session.token)).account)
        try files.remember(.locked)
        desk.restore()
        XCTAssertEqual(vault.reads,1)
        XCTAssertTrue(desk.locked)
        XCTAssertNil(desk.session)
        XCTAssertNil(desk.account)
        XCTAssertTrue(desk.book.drafts.isEmpty)
    }

    @MainActor func testExpiredOrMissingSessionLocksWithoutOpeningSignInOrErasingDrafts() async throws {
        let folder=URL.temporaryDirectory.appending(path:newID())
        defer {try? FileManager.default.removeItem(at:folder)}
        let files=DeviceStore(directory:folder)
        let entry=try AccountEntrance(reply(newID()),origin:Service.defaultOrigin,label:"iPad",source:nil,previous:nil)
        var book=try entry.opening(Notebook(),current:entry.account,guest:nil,copy:false)
        book.add(title:"Local revision",text:"Reeds")
        try files.write(book,session:entry.session)
        var expired=entry.session
        expired.expiresAt=1
        for stored in [nil,expired] {
            let vault=TestVault()
            try vault.replace(with:stored)
            try files.remember(.account)
            let desk=Desk(files:files,vault:vault)
            XCTAssertTrue(desk.locked)
            XCTAssertFalse(desk.signingInHere)
            XCTAssertNil(desk.session)
            XCTAssertNil(desk.account)
            XCTAssertNil(desk.panel)
            XCTAssertNil(try vault.session())
            XCTAssertEqual(try files.read(entry.session).text,"Reeds")
        }
        XCTAssertEqual(try files.entry(),.locked)
    }

    func testCopyRequiresUnchangedGuestDraftAndVerifiedDestination() throws {
        var guest=Notebook()
        guest.add(title:"Tidal range",text:"North shore")
        var page=InkPage()
        page.label="First sketch"
        guest.put(page)
        var second=InkPage()
        second.label="Second sketch"
        second.rank=2
        guest.put(second)
        guest.setWriting(true)
        let original=try XCTUnwrap(guest.local?.write)
        let response=reply(newID())
        let signIn=try entered(response,source:original)
        XCTAssertTrue(signIn.needsChoice)
        let declined=try signIn.opening(Notebook(),current:signIn.account,guest:guest,copy:false)
        XCTAssertTrue(declined.drafts.isEmpty)
        XCTAssertNil(declined.selected)
        let accepted=try signIn.opening(Notebook(),current:signIn.account,guest:guest,copy:true)
        XCTAssertEqual(accepted.owner,signIn.account.owner)
        XCTAssertEqual(accepted.title,guest.title)
        XCTAssertEqual(accepted.text,guest.text)
        XCTAssertNotEqual(accepted.selected,guest.selected)
        XCTAssertEqual(accepted.visiblePages.map(\.label),guest.visiblePages.map(\.label))
        XCTAssertEqual(accepted.visiblePages.count,2)
        XCTAssertTrue(Set(accepted.visiblePages.map(\.id)).isDisjoint(with:guest.visiblePages.map(\.id)))
        XCTAssertNil(accepted.local?.pending)
        XCTAssertEqual(guest.local?.write,original)
        var rendered=guest
        let storedPage=try XCTUnwrap(original.pages?.first)
        let preview=Data([1,2,3])
        XCTAssertTrue(rendered.receivePreview(note:original.note,page:storedPage.id,stamp:storedPage.stamp,data:preview))
        let withPreview=try signIn.opening(Notebook(),current:signIn.account,guest:rendered,copy:true)
        XCTAssertEqual(withPreview.visiblePages.first?.preview,preview)
        var revised=storedPage
        revised.drawing.append(1)
        rendered.put(revised)
        XCTAssertThrowsError(try signIn.opening(Notebook(),current:signIn.account,guest:rendered,copy:true))
        var changed=guest
        changed.edit(text:"The current is faster")
        XCTAssertThrowsError(try signIn.opening(Notebook(),current:signIn.account,guest:changed,copy:true))
        XCTAssertThrowsError(try signIn.opening(Notebook(),current:signIn.account,guest:nil,copy:true))
        XCTAssertThrowsError(try signIn.opening(Notebook(),current:reply(newID()).data!,guest:guest,copy:true))
        XCTAssertThrowsError(try signIn.opening(Notebook(),current:reply(signIn.account.owner).data!,guest:guest,copy:true))
    }

    func testSameVerifiedOwnerResumesAcrossMethodsWhileNamesAndEmailCannotMerge() throws {
        let first=try entered(reply(newID()))
        let directory=FileManager.default.temporaryDirectory.appending(path:newID())
        defer {try? FileManager.default.removeItem(at:directory)}
        let files=DeviceStore(directory:directory)
        try files.rememberSignIn(PreviousSignIn(first.session))
        let previous=try XCTUnwrap(files.lastSignIn())
        var saved=try first.opening(Notebook(),current:first.account,guest:nil,copy:false)
        saved.add(title:"Private draft",text:"Local revision")
        try files.write(saved,session:first.session)
        let second=try entered(reply(first.session.owner),previous:previous)
        XCTAssertFalse(second.different)
        XCTAssertFalse(second.needsChoice)
        let returned=try second.opening(files.read(second.session),current:second.account,guest:nil,copy:false)
        XCTAssertEqual(returned.selected,saved.selected)
        XCTAssertEqual(returned.text,"Local revision")
        let other=try entered(reply(newID()),previous:previous)
        XCTAssertEqual(other.hint,second.hint)
        XCTAssertTrue(other.different)
        XCTAssertTrue(other.needsChoice)
        XCTAssertEqual(other.previous?.fileKey,first.session.fileKey)
        let legacy=try JSONEncoder().encode(["fileKey":first.session.fileKey,"method":"apple"])
        XCTAssertEqual(try JSONDecoder().decode(PreviousSignIn.self,from:legacy).fileKey,first.session.fileKey)
        XCTAssertThrowsError(try other.opening(returned,current:other.account,guest:nil,copy:false))
        let separate=try other.opening(files.read(other.session),current:other.account,guest:nil,copy:false)
        XCTAssertTrue(separate.drafts.isEmpty)
        XCTAssertEqual(try files.read(first.session).text,saved.text)
        let marker=String(decoding:try JSONEncoder().encode(previous),as:UTF8.self)
        for secret in [first.session.token,first.session.owner,try XCTUnwrap(first.hint),saved.title] {
            XCTAssertFalse(marker.contains(secret))
        }
    }
}
