import XCTest
@testable import Carry

extension OfficeHoursTests {
    func testApprovalBindsEachWaitingQuestionAndTheCurrentPublishedCitation()throws {
        let first=OfficeMember(id:newID(),label:"Visitor 1",version:1,blocked:false,muted:false,reported:false)
        let second=OfficeMember(id:newID(),label:"Visitor 2",version:1,blocked:false,muted:false,reported:false)
        let current=board,group=newID()
        let a=OfficeQuestion(id:newID(),question:"What is due?",state:"queued",at:1,expires:current.expires,member:first.id,group:group)
        let b=OfficeQuestion(id:newID(),question:"When is it due?",state:"queued",at:2,expires:current.expires,member:second.id,group:group)
        let c=OfficeQuestion(id:newID(),question:"What time?",state:"queued",at:3,expires:current.expires,member:first.id,group:group)
        let reply="See page three."
        let opening=OfficeGroup(id:group,state:"draft",revision:2,answer:reply,source:current.facts[0].id,approved:nil,questions:[a,b,c])
        var room=OfficeRoom(id:newID(),space:space,state:"active",title:current.title,version:1,edition:1,open:1,expires:current.expires,
                            code:code,board:current,members:[first,second],groups:[opening])
        let selected=Set([a.id,b.id,c.id])
        let preview=try XCTUnwrap(OfficeDelivery(room,group:group,selected:selected,account:account,now:Date()))
        XCTAssertEqual(preview.people,2)
        XCTAssertEqual(preview.targets.count,3)
        XCTAssertEqual(preview.source,current.facts[0])
        XCTAssertNil(OfficeDelivery(room,group:group,selected:[a.id,b.id],account:account,now:Date()))
        XCTAssertNil(preview.command(in:room,account:account,now:current.expires.asDate))
        let command=try XCTUnwrap(preview.command(in:room,account:account,now:Date()))
        XCTAssertEqual(command.kind,"approve")
        XCTAssertEqual(command["recipients"],.strings(selected.sorted()))
        let body=try JSONEncoder().encode(command)
        for value in [a.question,b.question,first.id,first.label,code,reply,current.facts[0].statement] {
            XCTAssertNil(body.range(of:Data(value.utf8)))
        }
        room.board?.facts[0].source="Guide page 5"
        XCTAssertNil(preview.command(in:room,account:account,now:Date()))
        room.board=current
        room.members=[first,OfficeMember(id:second.id,label:second.label,version:2,blocked:true,muted:false,reported:false)]
        XCTAssertNil(preview.command(in:room,account:account,now:Date()))
        room.members=[first,second]
        room.groups=[OfficeGroup(id:group,state:"draft",revision:2,answer:reply+" Updated",source:current.facts[0].id,approved:nil,questions:[a,b,c])]
        XCTAssertNil(preview.command(in:room,account:account,now:Date()))
        room.groups=[OfficeGroup(id:group,state:"draft",revision:3,answer:reply,source:nil,approved:nil,questions:[a,b])]
        XCTAssertNil(preview.command(in:room,account:account,now:Date()))
    }
    func testRetryDisplaysOnlyUndeliveredQuestionsAndCannotReuseTheReview()throws {
        let current=board,id=newID()
        let member=OfficeMember(id:newID(),label:"Visitor",version:2,blocked:false,muted:false,reported:false)
        let sent=OfficeQuestion(id:newID(),question:"First",state:"answered",at:1,expires:current.expires,
                                reply:"Answered",sent:7,member:member.id,group:id)
        let next=OfficeQuestion(id:newID(),question:"Second",state:"queued",at:1,expires:current.expires,member:member.id,group:id)
        let pending=OfficeGroup(id:id,state:"partial",revision:3,answer:"Answered",source:nil,approved:6,questions:[sent,next])
        var room=OfficeRoom(id:newID(),space:space,state:"active",title:current.title,version:1,edition:1,open:1,
                            expires:current.expires,board:current,members:[member],groups:[pending])
        XCTAssertNil(OfficeDelivery(room,group:id,selected:[next.id,sent.id],account:account,now:Date()))
        let retry=try XCTUnwrap(OfficeDelivery(room,group:id,selected:[next.id],account:account,now:Date()))
        XCTAssertEqual(retry.delivered,1)
        XCTAssertEqual(retry.targets.map(\.id),[next.id])
        XCTAssertEqual(retry.kind,"send")
        XCTAssertEqual(retry.command(in:room,account:account,now:Date())?["recipients"],.strings([next.id]))
        room.groups=[OfficeGroup(id:id,state:"sent",revision:4,answer:"Answered",source:nil,approved:6,questions:[sent])]
        XCTAssertNil(retry.command(in:room,account:account,now:Date()))
    }
}
