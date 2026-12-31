#if !targetEnvironment(simulator) || !DEBUG || !CARRY_RECOVERY
#error("Record review checks require the isolated recovery runner.")
#endif
import XCTest
@testable import Carry

extension OfflineSessionTests {
    @MainActor func reviewSource(_ desk:Desk,stage:String)async throws {
        let text="Mira paid for ten lessons and has attended five."
        let revised="Mira paid for ten lessons and has attended six."
        func submit(_ next:ToolPreview)async throws {
            XCTAssertTrue(desk.submitTool(next))
            try await idle(desk)
            if !desk.book.toolQueue.isEmpty {await desk.refresh()}
            XCTAssertNil(desk.book.toolQueue.first?.problem)
            XCTAssertTrue(desk.book.toolQueue.isEmpty)
        }
        switch stage {
        case "mappingCreate":
            desk.edit(title:"Register",text:text)
            desk.signIn();try await idle(desk)
            await desk.confirmEntrance(copy:true);await desk.save()
            let note=try XCTUnwrap(desk.book.current)
            var draft=try ToolDraft.from(note,kind:"tutoring",zone:"UTC")
            draft.candidates[1].row.day="2026-02-12"
            let initial=try desk.book.planTool("preview",reason:"New lesson register.",book:draft.chosen,space:note.space,sources:draft.sources)
            try await submit(initial)
            XCTAssertEqual(desk.book.tools.first?.report.totals.first?.value,"5")
        case "mappingChange":
            desk.signIn();try await idle(desk)
            XCTAssertEqual(desk.book.tools.first?.state,"preview")
            XCTAssertEqual(desk.book.text,text)
            desk.edit(text:revised);await desk.save();try await idle(desk)
            XCTAssertEqual(desk.book.current?.revision,2)
            XCTAssertFalse(try XCTUnwrap(desk.book.tools.first).current(desk.book))
        case "mappingCompare":
            let old=try XCTUnwrap(desk.book.tools.first)
            let untouched=try desk.book.planTool("activate",reason:"Old wording.",current:old)
            await desk.refresh();try await idle(desk)
            var copy=desk.book
            XCTAssertThrowsError(try copy.queueTool(untouched))
            XCTAssertTrue(copy.toolQueue.isEmpty)
            let tool=try XCTUnwrap(desk.book.tools.first)
            XCTAssertFalse(tool.current(desk.book))
            var review=try ToolSourceReview(tool,in:desk.book)
            let i=try XCTUnwrap(review.lines.firstIndex{$0.candidate.cells["event"]=="Single"})
            let target=tool.book.rows[1]
            review.lines[i].choose(.update(target.id))
            review.lines[i].fields=["quantity"]
            let mapping=try review.preview(in:desk.book)
            XCTAssertEqual(mapping.book.rows.count,2)
            XCTAssertEqual(mapping.book.rows[0],tool.book.rows[0])
            XCTAssertEqual(mapping.book.rows[1].day,"2026-02-12")
            XCTAssertEqual(mapping.report.totals.first?.value,"4")
            XCTAssertEqual(tool.report.totals.first?.value,"5")
            try await submit(mapping)
            XCTAssertEqual(desk.book.tools.first?.state,"preview")
            XCTAssertTrue(try XCTUnwrap(desk.book.tools.first).current(desk.book))
        case "mappingUse":
            await desk.refresh();try await idle(desk)
            let tool=try XCTUnwrap(desk.book.tools.first)
            XCTAssertEqual(tool.book.rows[1].day,"2026-02-12")
            XCTAssertEqual(tool.book.rows[1].source?.phrase,revised)
            XCTAssertEqual(tool.history.last?.oldSources?.first?.revision,1)
            let changes=try XCTUnwrap(tool.history.last?.rows)
            XCTAssertEqual(changes.count,1)
            XCTAssertEqual(changes.first?.before?.source?.phrase,text)
            XCTAssertEqual(changes.first?.after?.cells["quantity"],"6")
            try await submit(desk.book.planTool("activate",reason:"Reviewed the corrected register.",current:tool))
            let active=try XCTUnwrap(desk.book.tool(tool.id))
            XCTAssertEqual(active.state,"active")
            let updated=try active.book.control(0,row:active.book.rows[0].id,on:active.book.day())
            try await submit(desk.book.planTool("add",reason:"Single lesson.",current:active,book:updated))
            XCTAssertEqual(desk.book.tools.first?.report.totals.first?.value,"3")
            let note=try XCTUnwrap(desk.book.current)
            let draft=try ToolDraft.from(note,kind:"tutoring",zone:"UTC")
            let extra=try desk.book.planTool("preview",reason:"Inspect another copy.",book:draft.chosen,space:note.space,sources:draft.sources)
            try await submit(extra)
            let other=try XCTUnwrap(desk.book.tool(extra.call.tool))
            try await submit(desk.book.planTool("reject",reason:"Keep the original tool only.",current:other))
            XCTAssertNil(desk.book.tool(other.id))
        case "mappingReturn":
            await desk.refresh();try await idle(desk)
            XCTAssertEqual(desk.book.tools.count,1)
            let tool=try XCTUnwrap(desk.book.tools.first)
            XCTAssertEqual(tool.book.rows.count,3)
            XCTAssertEqual(tool.report.totals.first?.value,"3")
            let exported=try ToolFile.open(ToolFile(data:tool).bytes())
            XCTAssertEqual(exported.data,tool)
            XCTAssertEqual(try exported.workingCopy().report().totals,tool.report.totals)
            XCTAssertEqual(desk.book.text,revised)
        default:XCTFail("Unknown tool review stage")
        }
    }
}
