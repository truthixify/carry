import XCTest
@testable import Carry

extension PaperTwinTests {
    func testOnlyCompleteCoherentEditionsMatchIssueReceipt()throws {
        let p=page(number:1,total:2)
        let q=page(number:2,total:2,batch:p.batch,space:p.space)
        let keys=(p.rows+q.rows).map(\.id)
        let call=PaperCall(space:p.space,command:["kind":.string("issue"),"day":.string(p.day),"batch":.string(p.batch),"tasks":.strings(keys)])
        XCTAssertTrue(PaperShelf(pages:[q,p]).registered(call))
        XCTAssertFalse(PaperShelf(pages:[p]).registered(call))
        XCTAssertFalse(PaperShelf(pages:[p,p]).registered(call))
        let wrong=page(number:2,total:2,batch:p.batch,space:newID())
        XCTAssertFalse(PaperShelf(pages:[p,wrong]).registered(call))
        let duplicate=PrintPage(id:newID(),batch:p.batch,space:p.space,day:p.day,edition:p.edition,number:2,
                                total:2,at:p.at,rows:p.rows)
        XCTAssertNil(PaperShelf(pages:[p,duplicate]).edition(p.batch,space:p.space))
        let reversed=PaperCall(space:p.space,command:call.command.setting("tasks",.strings(keys.reversed())))
        XCTAssertFalse(PaperShelf(pages:[q,p]).registered(reversed))
    }

    func testNextSheetSpansAllPagesExcludesCompletedAndRequiresFreshReview()throws {
        let first=page(number:1,total:2)
        let second=page(number:2,total:2,batch:first.batch,space:first.space)
        let added=ProjectTask(title:"Measure the current")
        let work=[ProjectTask(id:first.rows[0].task,title:"New title"),
                  ProjectTask(id:second.rows[0].task,title:second.rows[0].title,due:second.rows[0].due),
                  ProjectTask(id:second.rows[1].task,title:"Completed",done:true),
                  ProjectTask(title:"Digital item"),added,ProjectTask(title:"Unavailable source",note:newID())]
        let scan=PaperScan(id:newID(),space:first.space,file:newID(),revision:"1",digest:"test",mapping:"markers",at:2000,version:2,
                           page:second.id,rows:[],suggestions:[],added:[.init(task:added.id,title:added.title)],history:[])
        let owner=newID(),device=newID(),zone=try XCTUnwrap(TimeZone(identifier:"America/New_York"))
        let cal=Calendar.agenda(zone),now=try XCTUnwrap(cal.fromDay("2027-03-13"))
        func book(_ cursor:String,who:String)->Notebook {
            let a=Account(version:1,owner:who,name:"Reader",device:device,identity:"development",cursor:cursor,devices:[],
                          spaces:[Space(id:first.space,title:"Maps",organization:Organization(tasks:work)),
                                  Space(id:newID(),title:"Maps",organization:Organization(tasks:[ProjectTask(title:"Private")]))],
                          notes:[],reviews:[],worker:Worker(status:"disabled",checkedAt:nil),
                          library:ProjectLibrary(paper:PaperShelf(pages:[second,first],scans:[scan]),closed:[],activity:[]),
                          offlineUntil:now.addingTimeInterval(86400).alertMS)
            var b=Notebook(account:a);b.agenda.zone=zone.identifier
            return b
        }
        var b=book("original",who:owner)
        let plan=try XCTUnwrap(PaperFollowUp(b,space:first.space,after:scan.id,now:now))
        XCTAssertEqual(cal.dayKey(plan.day),"2027-05-15")
        XCTAssertEqual(plan.lines.map(\.origin),[.changed,.open,.additional,.handwritten])
        XCTAssertEqual(plan.lines.map(\.id),[work[0].id,work[1].id,work[3].id,work[4].id])
        let command=try plan.issue(in:b,day:plan.day,excluding:[work[1].id],now:now)
        XCTAssertEqual(command["tasks"]?.array.compactMap(\.string),[work[0].id,work[3].id,work[4].id])
        XCTAssertNil(PaperFollowUp(b,space:newID(),after:scan.id,now:now))
        XCTAssertNil(PaperFollowUp(b,space:first.space,after:newID(),now:now))
        XCTAssertThrowsError(try plan.issue(in:book("changed",who:owner),day:plan.day,excluding:[],now:now))
        XCTAssertThrowsError(try plan.issue(in:book("original",who:newID()),day:plan.day,excluding:[],now:now))
        XCTAssertThrowsError(try plan.issue(in:b,day:plan.day,excluding:[],now:now.addingTimeInterval(86400)))
        b.paperQueue=[PaperPost(id:newID(),device:device,call:PaperCall(space:first.space,command:["kind":.string("undo")]))]
        XCTAssertThrowsError(try plan.issue(in:b,day:plan.day,excluding:[],now:now))
    }
}
