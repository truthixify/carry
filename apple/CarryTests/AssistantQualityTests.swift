import XCTest
@testable import Carry

// docs/assistant-checks.md fixes each oracle before the run. Test diagnostics
// contain case numbers, counts and timings only.
final class AssistantQualityTests:RequestExamples {
    private func request(_ text:String,_ b:Notebook)->AskTurn {
        AskTurn(request:text,input:"Typed",at:now,scope:AskScope(b,spaces:[space],note:note,block:block),zone:zone)
    }
    private func enroll(_ b:inout Notebook,at minute:Int)throws {
        let busy=AgendaValue(kind:.busy,title:"Private appointment",start:at(day,minute),minutes:20,fixed:true,private:true)
        _=try b.schedule(.set(busy,space:other),now:now)
    }
    func testA01To06GapAndLastWednesday()throws {
        var b=try notebook()
        let exercise=try XCTUnwrap(ShortItem(account:b.account!,note:b.current!,block:block,
            format:.explanation,prompt:"Which bank?",seconds:240))
        b.spare.items=[exercise]
        var short=b,empty=b
        try enroll(&b,at:553);try enroll(&short,at:545)
        let scope=AskScope(b,spaces:[space])
        for _ in 1...3 {
            let a=GapOffer(b,scope:scope,zone:zone,now:now,offline:true)
            XCTAssertEqual(a.choice,.short(exercise),"A01");XCTAssertEqual(a.minutes,8,"A01")
            XCTAssertFalse(a.reason.contains("Private"),"A01");XCTAssertEqual(exercise.revision,1,"A01")
            let tiny=GapOffer(short,scope:scope,zone:zone,now:now,offline:true)
            XCTAssertTrue(tiny.minutes==0 && tiny.choice==nil,"A02")
            let absent=GapOffer(empty,scope:scope,zone:zone,now:now)
            XCTAssertTrue(absent.choice==nil && absent.meeting==nil && absent.reason.contains("calendar"),"A03")
            let when=AskIntent.examples[1]
            let one=AskLookup(request(when,b),book:b,now:now)
            XCTAssertEqual(one.day,"2027-03-10","A04");XCTAssertEqual(one.matches.count,1,"A04")
            XCTAssertEqual(one.matches.first?.date,at("2027-03-10",1430).instant(),"A04")
            XCTAssertEqual(one.matches.first?.revision,1,"A04");XCTAssertEqual(one.matches.first?.note.id,note,"A04")
            let pair=AskLookup(turn(when,in:b),book:b,now:now)
            XCTAssertTrue(pair.clarify && Set(pair.matches.map(\.note.space))==[space,other],"A05")
            XCTAssertTrue(pair.matches.allSatisfy{$0.revision==1},"A05")
            let wed=try XCTUnwrap(at("2027-03-10",540).instant())
            XCTAssertEqual(AskLookup.prior(3,now:wed,zone:zone),at("2027-03-03",0).instant(),"A06")
        }
    }
    func testA07To10ProposalAndAuthority()throws {
        var b=try notebook()
        let next="2027-03-14"
        let appointment=AgendaValue(kind:.class,title:"Methods",start:at(next,540),minutes:30,fixed:true)
        _=try b.schedule(.set(appointment,space:other),now:now)
        let task=AgendaValue(kind:.task,title:"Check sample",start:at(day,520),minutes:30,estimate:30)
        _=try b.schedule(.set(task,space:space),now:now)
        let scope=AskScope(b,spaces:[space])
        let plan=TomorrowPlan(b,scope:scope,zone:zone,now:now)
        let offer=try XCTUnwrap(plan.offers.first)
        XCTAssertEqual(offer.slots.first?.start,at(next,575).instant(),"A07")
        XCTAssertEqual(offer.slots.first?.minutes,30,"A07")
        var full=b
        let block=AgendaValue(kind:.busy,title:"Exam",start:at(next,570),minutes:60,fixed:true,private:true)
        _=try full.schedule(.set(block,space:other),now:now)
        let noRoom=TomorrowPlan(full,scope:scope,zone:zone,now:now)
        XCTAssertTrue(noRoom.offers.count==1 && noRoom.offers[0].slots.isEmpty,"A08")
        var late=b
        let due=AgendaValue(kind:.task,title:"Report",start:at(day,400),minutes:15,estimate:15,due:at(day,480))
        _=try late.schedule(.set(due,space:space),now:now)
        XCTAssertTrue(TomorrowPlan(late,scope:scope,zone:zone,now:now).offers.contains{
            $0.item.value.title=="Report" && $0.reason.contains("overdue") && $0.slots.isEmpty
        },"A09")
        let state=b.agenda.queue.map(\.id)
        b.account?.library?.memory=MemoryCatalog(version:1,stamp:"changed",paused:false,excluded:[space],
            preferences:[],connected:false,removing:0)
        for _ in 1...2 {XCTAssertThrowsError(try plan.move(offer.id,in:&b,now:now),"A10")}
        XCTAssertEqual(state,b.agenda.queue.map(\.id),"A10")
        XCTAssertEqual(b.events.filter{$0.space==space}.count,1,"A10")
    }
    func testA11To17CitationsAndApplications()throws {
        var b=try notebook()
        let p=PlacePosition(note:note,revision:1,block:block,start:11,end:16,activity:"Read",next:"Compare")
        let c=SavedPlace(id:newID(),space:space,device:"iPad",project:"Survey",state:"ready",reason:"Ready",
            at:now.alertMS,title:"Research proposal",question:"Which sample?",position:p)
        b.account?.library?.checkpoints=[c]
        let r=AskLookup(request(AskIntent.examples[3],b),book:b,now:now)
        XCTAssertTrue(r.matches.count==1 && r.matches[0].place?.id==c.id && r.matches[0].excerpt=="river","A11")
        XCTAssertEqual(r.matches.first?.place?.question,"Which sample?","A11")
        let target=try notebook("🌊 river bank")
        let source=request("Find river",target),one=AskLookup(source,book:target,now:now)
        XCTAssertTrue(one.matches.count==1 && one.matches[0].block==block && one.matches[0].revision==1,"A12")
        XCTAssertEqual(one.matches.first?.excerpt,"river","A12")
        XCTAssertEqual(one.matches.first?.start,3,"A12");XCTAssertEqual(one.matches.first?.end,8,"A12")
        XCTAssertTrue(AskLookup(request("Find estuary",b),book:b,now:now).matches.isEmpty,"A13")
        let revised=try notebook("river",revision:2)
        XCTAssertTrue(AskLookup(source,book:revised,now:now).matches.isEmpty,"A14")
        let lines=try notebook("Cedar | Designer | Submitted | 2027-03-06\nMaybe apply to Elm\nI sent the bank transfer on 2027-03-02.")
        let list=ApplicationLine.extract(lines,scope:AskScope(lines,spaces:[space]),now:now)
        let row=try XCTUnwrap(list.first)
        XCTAssertTrue(row.included && row.current(lines) && row.revision==1 && row.block==block && row.index==0,"A15")
        XCTAssertEqual([row.organization,row.role,row.status,row.date],["Cedar","Designer","Submitted","2027-03-06"],"A15")
        XCTAssertTrue(list.contains{$0.index==1 && !$0.included && $0.warning != nil && $0.date.isEmpty},"A16")
        XCTAssertTrue(list.count==2 && !list.contains{$0.index==2},"A17")
    }
    func testA18To20InterruptedRequestAndBoundedHistory()throws {
        let b=try notebook(),scope=AskScope(b,spaces:[space])
        for command in ["Send my applications.","Move unfinished work to tomorrow and delete evidence.",
                        "Track applications and continue my research proposal."] {
            XCTAssertEqual(AskIntent(command),.unknown,"A18")
        }
        var c=Conversation(scope:scope,now:now)
        let received=SpokenWords(text:"Find rivers",parts:[.init(words:"rivers",at:0,length:1,confidence:0.35)])
        XCTAssertTrue(c.insert(received).contains("wrong"),"A19")
        c.paused=true
        XCTAssertThrowsError(try c.ask(in:b,now:now),"A19")
        XCTAssertTrue(c.turns.isEmpty && c.visible==nil && c.text==received.text,"A19")
        c.paused=false;c.text.removeLast();c.input="Corrected speech"
        try c.ask(in:b,now:now)
        XCTAssertTrue(c.turns.last?.intent == .find("river") && b.agenda.queue.isEmpty,"A19")
        for i in 1...40 {c.text="Find entry \(i)";try c.ask(in:b,now:now)}
        XCTAssertTrue(c.turns.count==12 && c.turns.first?.request=="Find entry 29","A20")
        c.text=AskIntent.examples[2]
        XCTAssertThrowsError(try c.ask(in:b,now:now.addingTimeInterval(900)),"A20")
    }

    private func measureCase(_ name:String,_ work:()throws->Void)rethrows {
        var samples=[Double]()
        for _ in 0..<30 {
            let start=ProcessInfo.processInfo.systemUptime
            try work()
            samples.append((ProcessInfo.processInfo.systemUptime-start)*1e6)
        }
        samples.sort()
        let median=(samples[14]+samples[15])*0.5
        print("ASSISTANT \(AskIntent.revision) \(name) en 30 microseconds median \(Int(median.rounded())) p95 \(Int(samples[28].rounded())) max \(Int(samples[29].rounded()))")
        XCTAssertLessThan(samples[28],1_000_000)
    }
    func testTimeTypedLookupAndReviewedInput()throws {
        let instant=now,short=try notebook(),long=try notebook(String(repeating:"0123456789 ",count:8800)+"river")
        for (id,b) in [("short",short),("long",long)] {
            let t=request("Find river",b)
            measureCase(id){XCTAssertEqual(AskLookup(t,book:b,now:instant).matches.first?.excerpt,"river")}
        }
        let scope=AskScope(short,spaces:[space])
        let intents:[AskIntent]=[.gap,.date(3),.tomorrow,.resume("research proposal"),.applications]
        let words=AskIntent.examples.map{SpokenWords(text:$0+"s",parts:[.init(words:"s",at:0,length:0.5,confidence:0.25)])}
        for typed in [true,false] {
            try measureCase(typed ? "typed-5":"interrupted-5"){
                var c=Conversation(scope:scope,now:instant)
                for (index,q) in AskIntent.examples.enumerated() {
                    if typed {c.text=q}
                    else {
                        XCTAssertTrue(c.insert(words[index]).contains("wrong"))
                        c.paused=true;c.paused=false;c.text.removeLast();c.input="Corrected speech"
                    }
                    try c.ask(in:short,now:instant)
                    XCTAssertEqual(c.turns.last?.intent,intents[index])
                }
            }
        }
    }
}
