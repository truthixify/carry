import XCTest
@testable import Carry

extension LastBarTests {
    private func pick(_ book:Notebook)throws->(SourceFinding,SectionBlock) {
        let meta=try XCTUnwrap(book.account?.library?.files?.first)
        let target=try XCTUnwrap(EvidenceFile(meta,space:space,in:book.account))
        let result=try XCTUnwrap(SourceFinding(target,in:book))
        let line=FileViewData.Location(label:"Line 7",text:"The bend is upstream.",line:7)
        let hit=try XCTUnwrap(EvidencePassage.choices([line],query:"bend",limit:1).first)
        let ref=try XCTUnwrap(target.reference(for:hit.position,received:meta,account:book.account))
        return (result,ref)
    }

    func testFindingAddsMyWordsAndAnExactCitationInOneUndoableDraftEdit()throws {
        var book=notebook([source(Data("The bend is upstream.".utf8))])
        let previous=book.sections
        let (draft,evidence)=try pick(book)
        let words="📍 The turn is upstream."
        try draft.add("  "+words+"\n",evidence:evidence,to:&book)
        XCTAssertEqual(book.current?.blocks,previous)
        XCTAssertEqual(book.openDocument,note)
        XCTAssertEqual(book.sections.count,3)
        let line=book.sections[1],citation=book.sections[2]
        XCTAssertEqual(line.bodyText,words)
        XCTAssertEqual(citation["excerpt"]?.string,words)
        XCTAssertEqual(citation["start"],.int(0))
        XCTAssertEqual(citation["end"],.int(words.utf16.count))
        XCTAssertEqual(citation["block"]?.string,line.key)
        XCTAssertEqual(citation["revision"],.int(2))
        XCTAssertEqual(citation["evidence"]?.object,evidence)
        XCTAssertEqual(citation["style"],.string("citation"))
        XCTAssertEqual(book.documentCursor?[note]?.block,line.key)
        let reopened=try JSONDecoder().decode(Notebook.self,from:JSONEncoder().encode(book))
        XCTAssertEqual(reopened.local?.write,book.local?.write)
        XCTAssertEqual(reopened.local?.undo?.last,previous)
        book.updateSections(try XCTUnwrap(book.local?.undo?.last),command:"undo")
        XCTAssertEqual(book.sections,previous)
    }

    func testFindingDoesNotReplaceAPendingSaveOrUnrelatedEdits()throws {
        var book=notebook([source(Data("The bend is upstream.".utf8))])
        book.edit(text:"Existing work")
        let prior=try XCTUnwrap(book.local?.write)
        book.drafts[0].pending=prior
        book.drafts[0].queuedBy=device
        let (draft,evidence)=try pick(book)
        book.edit(text:"More work since sending")
        try draft.add("A new finding",evidence:evidence,to:&book)
        XCTAssertEqual(book.local?.pending,prior)
        XCTAssertEqual(book.sections.first?.bodyText,"More work since sending")
        XCTAssertEqual(book.local?.write.text,"More work since sending")
        XCTAssertEqual(book.sections.count,3)
    }

    func testFindingRefusesMissingAccessWrongFileAndOversizedOrEmptyText()throws {
        var book=notebook([source(Data("The bend is upstream.".utf8))])
        let (draft,evidence)=try pick(book)
        for words in [" \n",String(repeating:"🚣",count:8001)] {
            XCTAssertThrowsError(try draft.add(words,evidence:evidence,to:&book))
        }
        for ref in [evidence.setting("file",.string(newID())),evidence.setting("revision",.string("102")),
                    evidence.setting("position",nil)] {
            XCTAssertThrowsError(try draft.add("A finding",evidence:ref,to:&book))
        }
        book.selected=newID()
        XCTAssertThrowsError(try draft.add("A finding",evidence:evidence,to:&book))
        book.selected=note
        book.account?.library?.files=[]
        XCTAssertThrowsError(try draft.add("A finding",evidence:evidence,to:&book))
        XCTAssertTrue(book.drafts.isEmpty)
        XCTAssertNil(book.openDocument)
    }

    func testFindingMatchesOnlyUniqueTableKeysAndKeepsChosenUnit()throws {
        let headers=["Place","Count","Units"]
        let rows=[["North","12","responses"],["West","38","responses"]]
        let pick=try XCTUnwrap(EvidenceCell(headers,rows:rows,key:0,row:1,column:1,units:2))
        XCTAssertEqual(pick.position,["kind":.string("cell"),"row":.string("West"),"key":.string("Place"),
                                      "column":.string("Count"),"unitColumn":.string("Units")])
        XCTAssertNil(EvidenceCell(headers,rows:rows,key:0,row:1,column:1,units:1))
        XCTAssertNil(EvidenceCell(headers,rows:rows+[rows[1]],key:0,row:1,column:1,units:2))
        XCTAssertNil(EvidenceCell(["Place","Count","Count"],rows:rows,key:0,row:1,column:1,units:-1))
        XCTAssertNil(EvidenceCell(headers,rows:[["West",""]],key:0,row:0,column:1,units:-1))
        XCTAssertNil(EvidenceCell(headers,rows:[[String(repeating:"x",count:2001),"38"]],key:0,row:0,column:1,units:-1))
    }
    func testBoxDetailsMatchOnlyTheSelectedAccountAndItemWithinTheImportLimit() {
        let field=BoxSource(account:"field",label:"Example",item:"41001",grant:"root_readwrite",sample:true,folder:nil)
        func matches(_ account:String="field",item:String="41001",revision:String="101",bytes:Int=85,proof:String=String(repeating:"a",count:64))->Bool {
            BoxSelection(account:account,item:item,name:"Survey.csv",revision:revision,proof:proof,bytes:bytes).matches(field)
        }
        XCTAssertTrue(matches())
        XCTAssertFalse(matches("lab"))
        XCTAssertFalse(matches(item:"41002"))
        XCTAssertFalse(matches(revision:"-101"))
        XCTAssertFalse(matches(bytes:PickedSource.limit+1))
        XCTAssertFalse(matches(proof:"other"))
        let active=BoxSource(account:"sprite",label:"Connected",item:"41001",grant:"root_readwrite",sample:false,folder:nil)
        var account=Account(version:1,owner:owner,name:"Reader",device:device,identity:"workos",cursor:"1",
            devices:[],spaces:[Space(id:space,title:"Course")],notes:[],reviews:[],
            worker:Worker(status:"disabled",checkedAt:nil),library:ProjectLibrary(boxOptions:[field,active],closed:[],activity:[]))
        XCTAssertEqual(account.availableBoxes.map(\.account),["sprite"])
        account.library?.boxOptions=[field]
        XCTAssertTrue(account.availableBoxes.isEmpty)
    }
    func testFindingKeepsRoomForTheParagraphAndCitationWithoutTruncatingOtherSections()throws {
        var book=notebook([source(Data("The bend is upstream.".utf8))])
        let (draft,evidence)=try pick(book)
        let many=book.sections+(0..<498).map{SectionBlock.block("text",text:String($0))}
        book.updateSections(many,command:"insert")
        XCTAssertFalse(SourceFinding.hasRoom(in:book))
        XCTAssertThrowsError(try draft.add("Not enough room",evidence:evidence,to:&book))
        XCTAssertEqual(book.sections,many)
    }
}
