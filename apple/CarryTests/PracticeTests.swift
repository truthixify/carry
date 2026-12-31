import XCTest
@testable import Carry

final class PracticeTests:XCTestCase {
    let owner=newID(),space=newID(),device=newID(),note=newID(),block=newID()
    let passage="📒 Sum every element with a loop, including the last one."
    let inputs=[[],[4],[1,2,-1,5],[0,-1,0,1,8]]
    let zone=TimeZone(identifier:"Europe/Berlin")!
    func time(_ day:String,_ minute:Int)->AgendaStamp {AgendaStamp(day:day,zone:zone.identifier,minute:minute)}
    var now:Date {time("2027-04-05",480).instant()!}
    func notebook()->Notebook {
        let n=Note(id:note,space:space,title:"Loops",blocks:[["kind":.string("text"),"id":.string(block),"text":.string(passage)]],
                   revision:1,updatedAt:10,updatedBy:"iPhone",device:device)
        let a=Account(version:1,owner:owner,name:"Learner",device:device,identity:"development",cursor:"1",
            devices:[],spaces:[Space(id:space,title:"Course")],notes:[n],reviews:[],worker:Worker(status:"disabled",checkedAt:nil),
            library:ProjectLibrary(closed:[],activity:[]),offlineUntil:max(now,Date()).addingTimeInterval(86400*7).alertMS)
        return Notebook(account:a,selected:note)
    }
    func question(_ event:AgendaOccurrence?=nil,version:Int=1,id:String=newID())->PracticeCard {
        let r=PracticeRound(edition:1,number:1,concept:"Loops",prompt:"Sum the list",expected:"Include the last value",
                            explanation:"Use a strict upper bound",check:"loop",origin:"controlled",tests:inputs)
        return PracticeCard(id:id,space:space,note:note,version:version,revision:1,edition:1,style:"loop",difficulty:"standard",
            state:"active",title:"Arrays",reason:"Test",source:["kind":.string("passage"),"revision":.int(1),"block":.string(block),
                "start":.int(0),"end":.int(passage.utf16.count)],exam:event?.examRef,deadline:event?.when.alertMS,
            next:now.alertMS,streak:0,mastered:false,attempts:[],history:[],excerpt:passage,round:r)
    }
    func testLastElementEmptyBoundsAndAmbiguousCheck()throws {
        let first=try LoopPlan().run(inputs)
        XCTAssertEqual(first.map(\.expected),[0,4,7,8])
        XCTAssertEqual(first.map(\.actual),[0,0,2,0])
        XCTAssertEqual(first.map(\.passed),[true,false,false,false])
        XCTAssertTrue(try LoopPlan(limit:0).run(inputs).allSatisfy(\.passed))
        XCTAssertTrue(try LoopPlan(limit:1).run(inputs).allSatisfy{$0.problem != nil})
        XCTAssertThrowsError(try LoopPlan(step:"unknown").run(inputs))
        let r=PracticeRound(edition:1,number:1,concept:"Mean",prompt:"Average",expected:"7.5",explanation:"Divide",check:"numeric",origin:"generated")
        XCTAssertEqual(try r.localCheck(["text":.string("7.50")]).outcome,"correct")
        XCTAssertEqual(try r.localCheck(["text":.string("7.5 or 10")]).outcome,"compare")
    }
    func testSkippedDayReplansAroundTwoExamsAndChecksOnlyChangedItems()throws {
        var b=notebook()
        b.agenda.preferences=DayPreferences(begin:540,finish:600,between:0)
        let a=try b.schedule(.set(AgendaValue(kind:.exam,title:"First",start:time("2027-04-07",540),minutes:30,fixed:true),space:space))
        let z=try b.schedule(.set(AgendaValue(kind:.exam,title:"Later",start:time("2027-04-09",555),minutes:45,fixed:true),space:space))
        let exams=b.exams(for:space,after:now)
        XCTAssertEqual(exams.map(\.entry),[a.id,z.id])
        let early=question(exams.first),later=question(exams.last)
        b.account?.library?.practice=[later,early]
        let before=b.events
        let plan=PracticePlan(b,minutes:4,now:now,zone:zone)
        XCTAssertEqual(plan.work.map(\.card.id),[early.id,later.id])
        XCTAssertEqual(plan.work.first?.time,time("2027-04-05",540).instant())
        let missed=PracticePlan(b,minutes:4,now:time("2027-04-06",480).instant()!,zone:zone)
        XCTAssertEqual(missed.work.map(\.time),[time("2027-04-06",540).instant(),time("2027-04-07",570).instant()])
        XCTAssertTrue(missed.work.allSatisfy(\.overdue))
        XCTAssertEqual(before,b.events)
        let session=b.practiceSet(space:space,minutes:10,count:3,early:false,now:now)
        XCTAssertEqual(session.current(b,now:now)?.id,early.id)
        _=try b.schedule(.set(AgendaValue(kind:.exam,title:"Changed",start:time("2027-04-08",540),fixed:true),
                               id:a.id,space:space,version:a.version))
        XCTAssertFalse(early.eligible(in:b,now:now))
        XCTAssertEqual(session.current(b,now:now)?.id,later.id)
        XCTAssertNil(session.current(b,now:now.addingTimeInterval(600)))
    }
    func testThreeQuestionsOfflinePackRejectedAnswerAndRenewal()throws {
        var b=notebook()
        let q=question()
        b.account?.library?.practice=[q,question(),question(),question()]
        let session=b.practiceSet(space:space,minutes:14,count:3,early:false,now:now)
        XCTAssertEqual(session.selected.count,3)
        b.school.session=session
        var opts=PackOptions(goal:"Arrays",minutes:3,wifiOnly:false,practice:q.id)
        XCTAssertFalse(PackProposal(b.current!,options:opts,book:b).fits)
        opts.minutes=14
        let pack=try PackProposal(b.current!,options:opts,book:b).prepare(b)
        try pack.localCheck(b)
        let choice:SectionBlock=["kind":.string("loop"),"program":.object(LoopPlan().fields)]
        for pick in session.selected {
            let c=try XCTUnwrap(session.current(b,now:now))
            XCTAssertEqual(c.id,pick.card)
            try b.answerCard(c,choice:choice,seconds:8,now:now)
            XCTAssertThrowsError(try b.answerCard(c,choice:choice,seconds:8,now:now))
        }
        XCTAssertNil(session.current(b,now:now))
        var restored=try JSONDecoder().decode(Notebook.self,from:JSONEncoder().encode(b))
        XCTAssertEqual(restored.school.pending.count,3)
        XCTAssertEqual(restored.school.pending.first?.check?.outcome,"missed")
        restored.school.pending[0].problem="Changed"
        let failed=restored.school.pending[0]
        try restored.setLessonAside(failed)
        XCTAssertEqual(restored.keptLessons("practice").first?.check?.checks,try LoopPlan().run(inputs))
        restored.account?.library?.practice=[question(version:2,id:q.id)]
        XCTAssertFalse(pack.current(restored))
        restored.account?.offlineUntil=now.alertMS
        XCTAssertThrowsError(try restored.answerCard(restored.card(q.id)!,choice:choice,seconds:6,now:now))
        XCTAssertEqual(restored.current?.textBlock()?.text,passage)
    }
    func testLectureSelectionUsesUTF16AndClipSurvivesReopen()throws {
        var b=notebook()
        let id=try b.markMoment(note:note,at:4.5)
        var v=try XCTUnwrap(b.localMoment(id)?.value)
        try v.select(block,text:passage,selection:"Sum every element")
        XCTAssertEqual(v.passage?.start,3)
        XCTAssertEqual(v.selected(b.current!),"Sum every element")
        XCTAssertThrowsError(try v.select(block,text:passage,selection:"Not in the source"))
        v.before=2000;v.after=500
        let words=SpokenWords(text:"one two three",parts:[.init(words:"one",at:0,length:2,confidence:1),
            .init(words:"two",at:3,length:1,confidence:1),.init(words:"three",at:5,length:1,confidence:1)])
        XCTAssertEqual(v.segment(words),"two")
        b.school.local[0].value=v
        let reopened=try JSONDecoder().decode(Notebook.self,from:JSONEncoder().encode(b))
        XCTAssertEqual(reopened.localMoment(id)?.value,v)
    }
}
