import XCTest
@testable import Carry

final class ProjectMemoryTests:XCTestCase {
    let space=newID(),owner=newID(),device=newID()
    let day="2027-02-03"
    let zone=TimeZone(identifier:"Europe/Berlin")!
    func time(_ minute:Int)->AgendaStamp {AgendaStamp(day:day,zone:zone.identifier,minute:minute)}
    var now:Date {time(300).instant()!}
    func policy(_ minutes:Int?=nil,paused:Bool=false,excluded:Bool=false)->MemoryCatalog {
        let preferences=minutes.map{[MemoryPreference(space:space,minutes:$0,at:now.alertMS)]} ?? []
        return MemoryCatalog(version:1,stamp:"version",paused:paused,excluded:excluded ? [space]:[],
                          preferences:preferences,connected:false,removing:0)
    }
    func plan(_ b:Notebook)->DayPlan {DayPlan(b,day:day,zone:zone,now:now)}
    func start()throws->Notebook {
        let account=Account(version:1,owner:owner,name:"Reader",device:device,identity:"development",cursor:"c",devices:[],
            spaces:[Space(id:space,title:"River")],notes:[],reviews:[],worker:Worker(status:"disabled",checkedAt:nil),
            library:ProjectLibrary(memory:policy(),closed:[],activity:[]))
        var b=Notebook(account:account)
        b.agenda.preferences=DayPreferences(begin:540,finish:700,between:0,learn:true)
        let study=AgendaValue(kind:.session,title:"Review",start:time(565),minutes:45,estimate:45,fixed:false,private:false)
        let task=try b.schedule(.set(study,space:space))
        b.agenda.observations=[StudyDuration(space:space,entry:task.id,at:now,minutes:30)]
        return b
    }
    func testUserChoiceOverridesLearningAndExpiredPlanCannotBeAccepted()throws {
        var b=try start()
        let learned=try XCTUnwrap(plan(b).offers.first)
        XCTAssertEqual(learned.desired,30)
        b.account?.library?.memory=policy(20)
        let chosen=try XCTUnwrap(plan(b).offers.first)
        XCTAssertEqual(chosen.desired,20)
        XCTAssertNil(chosen.observed)
        XCTAssertThrowsError(try b.recordChoice(learned,day:day,zone:zone,choice:learned.answer))
        b.account?.library?.memory=policy(35)
        XCTAssertThrowsError(try b.recordChoice(chosen,day:day,zone:zone,choice:chosen.answer))
        XCTAssertEqual(plan(b).offers.first?.desired,35)
        b.account?.library?.memory=policy()
        XCTAssertEqual(plan(b).offers.first?.desired,30)
        b.agenda.preferences?.learn=false
        XCTAssertEqual(plan(b).offers.first?.desired,45)
    }
    func testExclusionAndPauseClearInferenceButKeepCalendar()throws {
        var b=try start()
        b.account?.library?.memory=policy(20,excluded:true)
        b.applyMemoryPrivacy()
        XCTAssertTrue(b.agenda.observations?.isEmpty==true)
        XCTAssertEqual(plan(b).offers.first?.desired,45)
        b=try start()
        b.account?.library?.memory=policy(paused:true)
        b.applyMemoryPrivacy()
        XCTAssertNil(b.agenda.observations)
        XCTAssertEqual(plan(b).offers.first?.desired,45)
        XCTAssertEqual(b.events.count,1)
    }
    func testSessionOnlyContextExpiresAndCannotFollowAnAccountChange()throws {
        let c=try XCTUnwrap(SessionContext(owner:owner,space:space,task:"  sample size ",minutes:7,now:now))
        XCTAssertTrue(c.active(owner,space,at:now.addingTimeInterval(419)))
        XCTAssertFalse(c.active(owner,space,at:now.addingTimeInterval(420)))
        XCTAssertFalse(c.active(newID(),space,at:now))
        XCTAssertFalse(c.active(owner,newID(),at:now))
        XCTAssertEqual(c.task,"sample size")
        let call=MemoryCall(owner:owner,version:2,kind:"exact",fields:["query":.string("count"),"spaces":.strings([space])])
        let text=String(decoding:try JSONEncoder().encode(call),as:UTF8.self)
        XCTAssertFalse(text.contains(c.task))
        XCTAssertFalse(text.contains("operation"))
    }
}
