import XCTest
@testable import Carry

extension OfflineSessionTests {
    @MainActor func runStorageStage(_ desk:Desk,_ stage:String)async throws {
        let required=Data("Essential map and depth marks".utf8)
        let extra=Data(String(repeating:"Optional reading.\n",count:1350).utf8)
        let kept=Data("Unsent observations".utf8)
        let subject="Harbor readings "+desk.label
        let optional="Guide "+desk.label+".txt"
        let title="Offline draft "+desk.label
        if stage=="storageCreate" {
            desk.edit(title:subject,text:"Look at the north shore.")
            desk.signIn()
            try await idle(desk)
            await desk.confirmEntrance(copy:true)
            await desk.save()
            let note=try XCTUnwrap(desk.book.current)
            let account=try XCTUnwrap(desk.account)
            XCTAssertEqual(note.title,subject)
            var selected=[String]()
            for source in [PickedSource(name:"Map "+desk.label+".txt",bytes:required),PickedSource(name:optional,bytes:extra)] {
                let call=source.call(owner:account.owner,space:note.space,previous:nil,encoding:"auto")
                let result=await desk.projectCall(call)
                XCTAssertEqual(result?.receipt?.file,call.file)
                selected.append(call.file)
            }
            let settings=PackOptions(goal:"Shore notes",wifiOnly:false,include:[selected[0]],extra:[selected[1]])
            let proposal=PackProposal(note,options:settings,book:desk.book)
            XCTAssertTrue(proposal.fits)
            await desk.preparePack(proposal)
            let pack=try XCTUnwrap(desk.book.offlinePacks.first)
            XCTAssertEqual(desk.packState(pack),.ready)
            let vault=try XCTUnwrap(desk.packFiles)
            let item=try XCTUnwrap(pack.entries.first{!$0.required})
            XCTAssertEqual(try vault.read(item),extra)
            _=try desk.inboxFiles.keep(PickedSource(name:"Observations.txt",bytes:kept),origin:"picked")
            let project=try XCTUnwrap(account.spaces.first{$0.id==note.space})
            XCTAssertTrue(desk.changeBook{$0.add(space:project,title:title,text:"Hand this in tomorrow.")})
            let report=try DeviceSpace(desk.book,store:desk.files,session:desk.session)
            let choice=try XCTUnwrap(report.extras.first)
            XCTAssertEqual(choice.items,[item])
            XCTAssertEqual(choice.bytes,extra.count)
            XCTAssertEqual(report.imports,kept.count)

            // A new reference opens in another window while confirmation is visible.
            let other=desk.files.atWindow(UUID())
            var sibling=desk.book
            sibling.selected=note.id
            sibling.edit(text:"A second window")
            let prior=note.blocks
            let citation:SectionBlock=["kind":.string("annotation"),"id":.string(newID()),
                "evidence":.object(["file":.string(item.meta.file),"revision":.string(item.meta.revision)])]
            sibling.drafts[0].write.blocks=prior+[citation]
            try other.write(sibling,session:desk.session)
            let denied=await desk.removeReviewedExtras(choice)
            XCTAssertFalse(denied)
            XCTAssertEqual(try vault.read(item),extra)
            XCTAssertEqual(try DeviceSpace(desk.book,store:desk.files,session:desk.session).removable,0)
            sibling.drafts[0].write.blocks=prior
            try other.write(sibling,session:desk.session)
            let checked=try DeviceSpace(desk.book,store:desk.files,session:desk.session)
            let confirmed=try XCTUnwrap(checked.extras.first)
            let removed=await desk.removeReviewedExtras(confirmed)
            XCTAssertTrue(removed)
            XCTAssertFalse(FileManager.default.fileExists(atPath:vault.original(item).path))
        } else {
            XCTAssertEqual(stage,"storageReopen")
            try await idle(desk)
            await desk.checkPacks()
        }
        let stored=try desk.files.read(desk.session)
        let active=try XCTUnwrap(stored.offlinePacks.first)
        let vault=try XCTUnwrap(desk.packFiles)
        XCTAssertEqual(active.entries.count,1)
        let main=try XCTUnwrap(active.entries.first)
        XCTAssertTrue(main.required)
        XCTAssertEqual(try vault.read(main),required)
        XCTAssertEqual(desk.packState(active),.ready)
        let report=try DeviceSpace(stored,store:desk.files,session:desk.session)
        XCTAssertEqual(report.readings,required.count)
        XCTAssertEqual(report.removable,0)
        XCTAssertFalse(report.incomplete)
        XCTAssertTrue(stored.drafts.contains{$0.write.title==title && $0.write.text=="Hand this in tomorrow."})
        XCTAssertEqual(try desk.inboxFiles.read(try XCTUnwrap(desk.inboxFiles.drafts().first)),kept)
        let file=try XCTUnwrap(stored.account?.library?.files?.first{$0.name==optional})
        XCTAssertEqual(file.digest,extra.sha256)
        let original=await desk.readFile(file.space,file.file,file.revision)
        XCTAssertEqual(original?.meta.digest,extra.sha256)
    }
}
