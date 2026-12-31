import XCTest
@testable import Carry

final class SwitchbookTests:RequestExamples {
    private let phrase="David paid for ten lessons and has attended five."
    private func mapping(_ b:Notebook,_ kind:String)throws->ToolDraft {
        try ToolDraft.from(XCTUnwrap(b.current),kind:kind,zone:zone.identifier,now:now)
    }
    private func approve(_ plan:ToolPreview,_ b:inout Notebook)throws->SavedTool {
        let c=plan.call,v=c.version+1
        let e=ToolEvent(version:v,kind:c.kind,author:b.owner,device:device,label:"iPhone",operation:plan.post.id,
                        at:now.alertMS,reason:c.reason,schema:1,rule:c.book.rule,effective:c.book.policies.last!.from,zone:c.book.zone,
                        state:"active",retroactive:c.retroactive==true,rows:plan.changes,before:plan.before?.report.totals ?? [],
                        after:c.expected.totals)
        let tool=SavedTool(id:c.tool,space:c.space,state:"active",version:v,schema:1,rule:c.book.rule,sources:c.sources,
                           book:c.book,report:c.expected,history:(plan.before?.history ?? [])+[e])
        b.account?.library?.tools=[.saved(tool)]
        return tool
    }
    func testOriginalWordingProposedRegisterRefinementCurrentRuleAndPortableLedger()throws {
        var b=try notebook(phrase)
        let draft=try mapping(b,"tutoring")
        XCTAssertEqual(AskIntent("Build a lesson register from this note"),.tool)
        XCTAssertEqual(AskIntent("Send my lesson register"),.unknown)
        let first=draft.chosen
        XCTAssertTrue(first.views.indices.contains(first.allRowsView))
        XCTAssertNil(first.views[first.allRowsView].field)
        var onlyFilters=first
        onlyFilters.views.removeAll{$0.field==nil}
        XCTAssertEqual(onlyFilters.allRowsView,-1)
        XCTAssertEqual(first.rows.map{$0.cells["quantity"]},["10","5"])
        XCTAssertEqual(first.rows.map{$0.source?.phrase},[phrase,phrase])
        let preview=try b.planTool("preview",reason:"Start a register",book:first,space:space,sources:draft.sources)
        XCTAssertEqual(preview.report.totals.first?.value,"5")
        XCTAssertTrue(b.tools.isEmpty);XCTAssertTrue(b.toolQueue.isEmpty)
        let tool=try approve(preview,&b)
        let words="From today, paired lessons use half a credit."
        let policy=try XCTUnwrap(ToolRefinement(words,in:first,now:now).rule)
        XCTAssertEqual(policy.from,day)
        let second=try first.revise(from:day,formulas:policy.formulas,retroactive:false)
        XCTAssertEqual(first.rows,second.rows)
        let next=try b.planTool("policy",reason:words,current:tool,book:second)
        let edited=try approve(next,&b)
        let third=try second.control(1,row:first.rows[0].id,on:day)
        let entry=try b.planTool("add",reason:"Paired",current:edited,book:third)
        XCTAssertEqual(entry.report.totals.first?.value,"4.5")
        XCTAssertEqual(entry.changes.count,1)
        let latest=try approve(entry,&b)
        XCTAssertEqual(latest.history.last?.after.first?.value,"4.5")
        let exported=try ToolFile(data:latest).bytes()
        let file=try ToolFile.open(exported)
        XCTAssertEqual(file.data,latest)
        let copy=try file.workingCopy()
        XCTAssertEqual(try copy.report().totals,latest.report.totals)
        XCTAssertTrue(Set(copy.rows.map(\.id)).isDisjoint(with:latest.book.rows.map(\.id)))
        XCTAssertTrue(copy.rows.allSatisfy{$0.source==nil})
        XCTAssertEqual(b.current?.textBlock()?.text,phrase)
        XCTAssertThrowsError(try ToolRefinement("send the records by email",in:first,now:now))
    }
    func testCourseworkDependenciesReturnAfterReopeningAndSurviveIndependentCopy()throws {
        var b=try notebook("Sketch due 2027-04-01\nSubmission requires Sketch due 2027-04-02")
        let draft=try mapping(b,"coursework"),v=draft.chosen
        XCTAssertEqual(v.rows.count,2)
        let sketch=try XCTUnwrap(v.rows.first),submission=try XCTUnwrap(v.rows.last)
        XCTAssertEqual(submission.cells["requires"],sketch.id)
        let initial=try b.planTool("preview",reason:"Assignments",book:v,space:space,sources:draft.sources)
        XCTAssertEqual(initial.report.rows[1].notes,["Blocked by Sketch"])
        let accepted=try approve(initial,&b)
        let early=try v.control(0,row:submission.id,on:day)
        XCTAssertThrowsError(try b.planTool("correct",reason:"Too early",current:accepted,book:early))
        let cleared=try v.control(0,row:sketch.id,on:day)
        XCTAssertEqual(try cleared.report().rows[1].cells["ready"],"yes")
        let reopened=try cleared.control(0,row:sketch.id,on:day)
        XCTAssertEqual(try reopened.report().rows[1].notes,["Blocked by Sketch"])
        let copy=try ToolFile(data:accepted).workingCopy()
        XCTAssertEqual(copy.rows[1].cells["requires"],copy.rows[0].id)
        XCTAssertNotEqual(copy.rows[0].id,sketch.id)
    }
    func testApplicationReviewInvalidDatesDuplicatesAndStaleActivation()throws {
        var b=try notebook("Atlas | Clerk | Submitted | 2027-03-01\nAtlas | Clerk | Submitted | 2027-03-01\nHill | Writer | Applied | 2027-02-29")
        var draft=try mapping(b,"applications")
        XCTAssertEqual(draft.candidates.map(\.include),[true,false,false])
        XCTAssertEqual(draft.excluded,2)
        draft.candidates[2].row.cells["submitted"]="2027-02-28"
        draft.candidates[2].include=true
        let preview=try b.planTool("preview",reason:"New application list",book:draft.chosen,space:space,sources:draft.sources)
        XCTAssertEqual(preview.report.rows.count,2)
        XCTAssertEqual(preview.report.rows[1].cells["submitted"],"2027-02-28")
        var pending=b
        try pending.queueTool(preview)
        let restored=try JSONDecoder().decode(Notebook.self,from:JSONEncoder().encode(pending))
        XCTAssertEqual(restored.activeChanges.first?.id,preview.post.id)
        XCTAssertEqual(restored.toolQueue.first?.call,preview.call)
        XCTAssertThrowsError(try pending.queueTool(preview))
        pending.toolQueue[0].call.owner=other
        XCTAssertFalse(pending.validDrafts)
        b=try notebook("Other words.",revision:2)
        XCTAssertFalse(draft.current(b))
        XCTAssertThrowsError(try b.queueTool(preview))
        XCTAssertTrue(b.toolQueue.isEmpty)
    }
    func testUnknownFormatRoundTripsWithoutActivationOrOutsidePrivileges()throws {
        let data=Data(#"{"book":{"format":999,"newControl":"future"},"extra":true}"#.utf8)
        let blocked=try JSONDecoder().decode(ToolEnvelope.self,from:data)
        XCTAssertNil(blocked.saved)
        let saved=try JSONEncoder().encode(blocked)
        XCTAssertEqual(try JSONDecoder().decode(Value.self,from:saved),try JSONDecoder().decode(Value.self,from:data))
        XCTAssertThrowsError(try ToolFile.open(saved))
    }
    func testRecognizedColumnsAndNaturalControls()throws {
        let b=try notebook("Exercise | Planned sets | Planned reps | Sets | Reps per set\nPress | 3 | 10 | 3 | 8")
        let draft=try mapping(b,"training")
        XCTAssertEqual(draft.chosen.rows.count,1)
        XCTAssertEqual(try draft.chosen.report().totals.first?.value,"24")
        let renamed=try ToolRefinement("Rename Exercise to Movement",in:draft.chosen)
        XCTAssertEqual(renamed.edited.label("name"),"Movement")
        let filter=try ToolRefinement("Show only Movement is Press",in:renamed.edited)
        XCTAssertEqual(filter.edited.views.first?.field,"name")
        XCTAssertEqual(filter.edited.views.first?.value,"Press")
        let extra=try ToolRefinement("Add a text field called Gym",in:filter.edited)
        XCTAssertEqual(extra.edited.fields.last?.label,"Gym")
        XCTAssertEqual(try extra.edited.report().totals.first?.value,"24")
    }
}

extension SwitchbookTests {
    func testAChangedPhraseCanCorrectOneFieldWithoutReplacingTheLedger()throws {
        var original=try notebook(phrase)
        var draft=try mapping(original,"tutoring")
        let earlier="2027-03-01"
        draft.candidates[1].row.day=earlier
        let plan=try original.planTool("preview",reason:"Register",book:draft.chosen,space:space,sources:draft.sources)
        let current=try approve(plan,&original)
        let revised="Dave paid for twelve lessons and has attended six."
        var book=try notebook(revised,revision:2)
        book.account?.library?.tools=[.saved(current)]
        var check=try ToolSourceReview(current,in:book,now:now)
        XCTAssertEqual(check.lines.count,2)
        XCTAssertEqual(try check.preview(in:book).book,current.book)
        let target=current.book.rows[1].id
        check.lines[1].choose(.update(target))
        let relink=try check.preview(in:book)
        XCTAssertEqual(relink.book.rows[1].source?.phrase,revised)
        XCTAssertEqual(relink.book.rows[1].cells,current.book.rows[1].cells)
        check.lines[1].fields=["quantity"]
        let proposal=try check.preview(in:book)
        XCTAssertEqual(proposal.report.totals.first?.value,"4")
        XCTAssertEqual(proposal.book.rows.count,2)
        XCTAssertEqual(proposal.book.rows[0],current.book.rows[0])
        let row=try XCTUnwrap(proposal.book.row(target))
        XCTAssertEqual(row.cells["name"],"David")
        XCTAssertEqual(row.day,earlier)
        XCTAssertEqual(row.version,2)
        XCTAssertEqual(row.source?.revision,2)
        XCTAssertTrue(book.toolQueue.isEmpty)
        var duplicate=check
        duplicate.lines[0].choose(.update(target))
        XCTAssertThrowsError(try duplicate.preview(in:book))
        check.lines[1].fields=["credits"]
        XCTAssertThrowsError(try check.preview(in:book))
        check.lines[1].choose(.update(current.book.rows[0].id))
        XCTAssertTrue(check.lines[1].fields.isEmpty)
        check.lines[1].choose(.update(newID()))
        XCTAssertThrowsError(try check.preview(in:book))
        book.edit(text:"A newer local change")
        XCTAssertFalse(proposal.call.currentSources(book))
        XCTAssertThrowsError(try book.queueTool(proposal))
        XCTAssertTrue(book.toolQueue.isEmpty)
    }

    func testCountRepeatedRowsAndKeepTheSelectedPrerequisite()throws {
        let line="Graph due 2027-04-18"
        var b=try notebook(line)
        let draft=try mapping(b,"coursework")
        let plan=try b.planTool("preview",reason:"Read the graph",book:draft.chosen,space:space,sources:draft.sources)
        let active=try approve(plan,&b)
        let row=try XCTUnwrap(active.book.rows.first)
        var changed=try notebook(line+"\n"+line,revision:2)
        changed.account?.library?.tools=[.saved(active)]
        var same=try ToolSourceReview(active,in:changed,now:now)
        XCTAssertEqual(same.lines.count,1)
        XCTAssertEqual(try same.preview(in:changed).book.rows,[row])
        same.lines[0].choose(.add)
        XCTAssertEqual(try same.preview(in:changed).book.rows.count,2)
        var latest=try notebook(line+"\nReport requires Graph due 2027-04-19",revision:3)
        latest.account?.library?.tools=[.saved(active)]
        XCTAssertThrowsError(try same.preview(in:latest))
        var review=try ToolSourceReview(active,in:latest,now:now)
        review.lines[0].choose(.add)
        let update=try review.preview(in:latest)
        XCTAssertEqual(update.book.rows.last?.cells["requires"],row.id)
        XCTAssertTrue(update.report.rows.last?.notes.contains(where:{$0.hasPrefix("Blocked by ")})==true)
        review.lines[0].candidate.cells["requires"]=newID()
        XCTAssertThrowsError(try review.preview(in:latest))
        XCTAssertTrue(latest.toolQueue.isEmpty)
    }
}

extension SwitchbookTests {
    func testTryTheSameControlAcrossTheEffectiveDateWithoutWriting()throws {
        var b=try notebook(phrase)
        let draft=try mapping(b,"tutoring"),initial=draft.chosen
        let registration=try b.planTool("preview",reason:"Register",book:initial,space:space,sources:draft.sources)
        let tool=try approve(registration,&b)
        let row=initial.rows[0].id
        let change=try ToolRefinement("From today, paired lessons use half a credit.",in:initial,now:now)
        let terms=try XCTUnwrap(change.rule)
        let book=try initial.revise(from:terms.from,formulas:terms.formulas,retroactive:false)
        let p=try b.planTool("policy",reason:change.explanation,current:tool,book:book)
        XCTAssertEqual(ToolImpact(p).changedRules,0)
        let earlier=try ToolTrial(p,in:b,index:1,row:row,day:"2027-03-12")
        XCTAssertEqual(earlier.prior?.totals.first?.value,"4")
        XCTAssertEqual(earlier.projected.totals.first?.value,"4")
        let later=try ToolTrial(p,in:b,index:1,row:row,day:day)
        XCTAssertEqual(later.prior?.totals.first?.value,"4")
        XCTAssertEqual(later.projected.totals.first?.value,"4.5")
        XCTAssertEqual(later.changes.count,1)
        let filter=try XCTUnwrap(later.effects.views.first{$0.label=="Paired lessons"})
        XCTAssertTrue(filter.before.isEmpty)
        XCTAssertEqual(filter.after,[try XCTUnwrap(later.book.rows.last?.id)])
        XCTAssertEqual(filter.changed,1)
        XCTAssertEqual(p.book.rows,initial.rows)
        XCTAssertEqual(b.tools.first?.report.totals.first?.value,"5")
        XCTAssertTrue(b.toolQueue.isEmpty)
        XCTAssertThrowsError(try ToolTrial(p,in:b,index:1,row:row,day:"2027-02-29"))
        XCTAssertThrowsError(try ToolTrial(p,in:b,index:1,row:newID(),day:day))
        XCTAssertThrowsError(try ToolTrial(p,in:b,index:8,row:row,day:day))
        b.edit(text:"New words")
        XCTAssertThrowsError(try ToolTrial(p,in:b,index:1,row:row,day:day))
    }
    func testTrialShowsLinkedChangesAndEnforcesPrerequisites()throws {
        let b=try notebook("Sketch due 2027-04-01\nSubmission requires Sketch due 2027-04-02")
        let draft=try mapping(b,"coursework"),v=draft.chosen
        let p=try b.planTool("preview",reason:"Assignments",book:v,space:space,sources:draft.sources)
        XCTAssertThrowsError(try ToolTrial(p,in:b,index:0,row:v.rows[1].id,day:day))
        let x=try ToolTrial(p,in:b,index:0,row:v.rows[0].id,day:day)
        XCTAssertEqual(x.changes.count,2)
        XCTAssertEqual(x.effects.indirect,1)
        XCTAssertEqual(x.projected.rows[1].cells["ready"],"yes")
        XCTAssertTrue(x.effects.views.contains{$0.changed==2})
        XCTAssertTrue(b.tools.isEmpty);XCTAssertTrue(b.toolQueue.isEmpty)
    }
    func testRejectAndReopenEarlierDateComparisonWithoutPartialEdits()throws {
        var b=try notebook(phrase)
        let draft=try mapping(b,"tutoring")
        var initial=draft.chosen
        for i in initial.rows.indices {initial.rows[i].day="2027-03-10"}
        let original=try initial.control(1,row:initial.rows[0].id,on:"2027-03-12")
        let tool=try approve(b.planTool("preview",reason:"Study",book:original,space:space,sources:draft.sources),&b)
        let change=try ToolRefinement("From 2027-03-11, paired lessons use half a credit.",in:original,now:now)
        let terms=try XCTUnwrap(change.rule)
        func preview(_ current:Notebook)throws->ToolPreview {
            let next=try original.revise(from:terms.from,formulas:terms.formulas,retroactive:true)
            return try current.planTool("policy",reason:change.explanation,current:tool,book:next,retroactive:true)
        }
        let discarded=try preview(b)
        XCTAssertTrue(discarded.call.retroactive==true)
        XCTAssertEqual(ToolImpact(discarded).changedRules,1)
        XCTAssertEqual(discarded.changes.map(\.id),[original.rows[2].id])
        XCTAssertEqual(discarded.report.totals.first?.value,"4.5")
        XCTAssertEqual(b.tools.first?.book,original)
        XCTAssertTrue(b.toolQueue.isEmpty)
        let retry=try preview(b)
        XCTAssertNotEqual(discarded.post.id,retry.post.id)
        XCTAssertEqual(discarded.changes,retry.changes)
        try b.queueTool(retry)
        XCTAssertThrowsError(try b.queueTool(discarded))
        XCTAssertEqual(b.toolQueue.map(\.id),[retry.post.id])
    }
}

extension SwitchbookTests {
    func testUnusedFutureRuleExplainsFieldsAndRejectsFixedFailures()throws {
        let b=try notebook(phrase),draft=try mapping(b,"tutoring")
        let accepted=draft.chosen
        let original=try accepted.report()
        for (formula,reason) in [("unit(divide(quantity,minus(1,1)),\"credits\")","zero"),
                                 ("unit(1,\"EUR\")","units"),("credits","Circular")] {
            XCTAssertThrowsError(try accepted.revise(from:"2028-02-29",formulas:["credits":formula],retroactive:false)){error in
                let issue=error as? ToolIssue
                XCTAssertEqual(issue?.field,"credits")
                XCTAssertTrue(issue?.message.contains(reason)==true)
            }
            XCTAssertEqual(try accepted.report(),original)
        }
        let next=try accepted.revise(from:"2028-02-29",formulas:["credits":"unit(quantity,\"credits\")"],retroactive:false)
        XCTAssertEqual(try ToolRuntime.references(next,rule:1)["credits"],["event","quantity"])
        XCTAssertEqual(try ToolRuntime.references(next,rule:2)["credits"],["quantity"])
        XCTAssertEqual(try next.report().totals,original.totals)
        XCTAssertEqual(next.rows,accepted.rows)
        var record=accepted.rows[0]
        record.day="2027-02-29"
        XCTAssertThrowsError(try accepted.updating(record,adding:false).report()){error in
            let issue=error as? ToolIssue
            XCTAssertEqual(issue?.field,"day");XCTAssertEqual(issue?.row,record.id)
        }
        XCTAssertTrue(b.toolQueue.isEmpty)
    }

    func testFailedLargeRecalculationPreservesEveryRowAndAnEditableCopy()throws {
        var b=try notebook("Reading")
        let draft=try mapping(b,"list")
        var initial=draft.chosen
        let row=try XCTUnwrap(initial.rows.first)
        initial.rows=(0..<160).map{i in
            var next=row;next.id=newID();next.cells["name"]="Record \(i)";return next
        }
        let original=try approve(b.planTool("preview",reason:"Large project",book:initial,space:space,sources:draft.sources),&b)
        let archive=try ToolFile(data:original).bytes()
        var broken=initial
        broken.fields.append(ToolField(id:"grouped",label:"Subtotal",type:"integer",required:true,computed:true))
        broken.fields.append(ToolField(id:"again",label:"Another",type:"integer",required:true,computed:true))
        broken.policies[0].formulas["grouped"]="group(quantity,name)"
        broken.policies[0].formulas["again"]="group(grouped,name)"
        XCTAssertThrowsError(try ToolRuntime.report(broken,review:true)){error in
            XCTAssertEqual((error as? ToolIssue)?.code,"limit")
        }
        XCTAssertEqual(b.tools.first,original)
        XCTAssertTrue(b.toolQueue.isEmpty)
        let decoded=try ToolFile.open(archive)
        XCTAssertEqual(decoded.data?.history,original.history)
        let restored=try decoded.workingCopy()
        XCTAssertEqual(restored.rows.count,160)
        XCTAssertEqual(try restored.report().totals,original.report.totals)
        XCTAssertEqual(restored.rows.map(\.cells),original.book.rows.map(\.cells))
    }
}
