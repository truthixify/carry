import XCTest
@testable import Carry

extension OfflineSessionTests {
    @MainActor func runQuoteStage(_ desk:Desk,_ stage:String) async throws {
        let sentence="We received 40 responses."
        let subject="North and west results"
        let plain="Survey.txt"
        func latest(_ name:String)->FileInfo? {desk.account?.library?.files?.first{$0.name==name}}
        func store(_ text:String,file:String,space:String) async throws -> FileInfo {
            let picked=PickedSource(name:file,bytes:Data(text.utf8))
            let call=picked.call(owner:try XCTUnwrap(desk.account?.owner),space:space,previous:latest(file),encoding:"auto")
            let reply=await desk.projectCall(call)
            XCTAssertEqual(reply?.receipt?.file,call.file)
            return try XCTUnwrap(latest(file))
        }
        func reference(_ file:FileInfo,count:Int) async throws -> SectionBlock {
            let target=try XCTUnwrap(EvidenceFile(file,space:file.space,in:desk.account))
            let reply=await desk.readFile(file.space,file.file,file.revision)
            let source=try XCTUnwrap(reply)
            let matches=EvidencePassage.choices(try XCTUnwrap(source.details?.locations),query:"40",limit:31)
            XCTAssertEqual(matches.count,count)
            let chosen=try XCTUnwrap(matches.last)
            XCTAssertEqual(chosen.position["whole"],.bool(false))
            if count==2 {XCTAssertEqual(chosen.id.start,("📚 North 40, west " as NSString).length)}
            return try XCTUnwrap(target.reference(for:chosen.position,received:source.meta,account:desk.account))
        }
        if stage=="quoteCreate" {
            desk.edit(title:subject,text:sentence)
            desk.signIn()
            try await idle(desk)
            await desk.confirmEntrance(copy:true)
            await desk.save()
            let original=try XCTUnwrap(desk.book.current)
            XCTAssertEqual(original.revision,1)
            let first=try await store("📚 North 40, west 40 units",file:plain,space:original.space)
            let ref=try await reference(first,count:2)
            let annotation=SectionBlock.block("annotation",text:"West survey")
                .setting("style",.string("citation")).setting("author",.string("Reader")).setting("evidence",.object(ref))
            let anchor=try XCTUnwrap(original.blocks[0].anchoring(annotation,selection:Selection(start:12,length:2),revision:1))
            desk.documentChange(original.blocks+[anchor],command:"annotate")
            await desk.save()
            XCTAssertEqual(desk.book.current?.revision,2)
            XCTAssertEqual(desk.account?.library?.claims?.first?.state,"valid")
            return
        }
        if stage=="quoteChange" {desk.signIn();try await idle(desk)}
        else {await desk.refresh()}
        let account=try XCTUnwrap(desk.account)
        let note=try XCTUnwrap(account.notes.first{$0.title==subject})
        desk.select(note.id)
        XCTAssertEqual(note.blocks[0].bodyText,sentence)
        if stage=="quoteChange" {
            let old=try XCTUnwrap(latest(plain))
            let pinned=try XCTUnwrap(EvidenceFile(old,space:note.space,in:account))
            let second=try await store("📚 North 12, west 40 units",file:plain,space:note.space)
            XCTAssertFalse(pinned.accepts(old,account:desk.account))
            XCTAssertEqual(second.revision,"2")
            XCTAssertEqual(desk.account?.library?.claims?.first?.state,"valid")
            XCTAssertFalse(desk.decisions.contains{$0.active && $0.evidence != nil})
            _=try await store("📚 North 12, west 38 units",file:plain,space:note.space)
            XCTAssertEqual(desk.decisions.filter{$0.active && $0.evidence != nil}.count,1)
            return
        }
        let claim=try XCTUnwrap(account.library?.claims?.first)
        if stage=="quoteRelink" {
            XCTAssertEqual(claim.before?.value,"40")
            XCTAssertEqual(claim.after?.value,"38")
            XCTAssertEqual(claim.current,"3")
            let pending=try XCTUnwrap(desk.decisions.first{$0.id==claim.decision && $0.active})
            let corrected=try await store("Adjusted totals\n📚 West counted 40 responses",file:"Final.txt",space:note.space)
            let chosen=try await reference(corrected,count:1)
            let request:SectionBlock=["kind":.string("reattach"),"claim":.string(claim.id),"note":.string(note.id),
                "base":.int(note.revision),"version":.int(pending.version),"decision":.string(pending.id),
                "comparedRevision":.string("3"),"evidence":.object(chosen)]
            let call=EvidenceCall(owner:account.owner,space:note.space,command:request)
            let first=await desk.projectCall(call)
            let repeated=await desk.projectCall(call)
            XCTAssertEqual(first?.receipt?.revision,3)
            XCTAssertEqual(repeated?.receipt?.operation,first?.receipt?.operation)
            XCTAssertEqual(repeated?.receipt?.revision,3)
            return
        }
        XCTAssertEqual(stage,"quoteRead")
        XCTAssertEqual(claim.state,"valid")
        XCTAssertEqual(note.revision,3)
        let final=try XCTUnwrap(latest("Final.txt"))
        XCTAssertEqual(claim.source["file"]?.string,final.file)
        XCTAssertEqual(claim.source["position"]?.object["number"]?.integer,2)
        XCTAssertEqual(claim.before?.value,"40")
        XCTAssertFalse(desk.decisions.contains{$0.active && $0.evidence != nil})
        let notices=AlertPlan(desk.book).events.filter{$0.message?.source=="decision" && $0.family == .sync}
        XCTAssertEqual(notices.count,1)
        let ended=try XCTUnwrap(notices.first)
        XCTAssertTrue(ended.ended)
        XCTAssertNotNil(desk.recordedDecision(ended))
        await desk.perform(Call(action:"history",note:note.id))
        let prior=try XCTUnwrap(desk.history.first{$0.revision==2})
        XCTAssertEqual(prior.blocks.last?["evidence"]?.object["file"]?.string,latest(plain)?.file)
    }
}
