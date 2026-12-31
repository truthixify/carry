import XCTest
@testable import Carry

class RequestExamples:XCTestCase {
    let space=newID(),other=newID(),owner=newID(),note=newID(),block=newID(),device=newID()
    let zone=TimeZone(identifier:"America/New_York")!
    let day="2027-03-13"
    var now:Date {at(day,540).instant()!}
    func at(_ day:String,_ minute:Int)->AgendaStamp {AgendaStamp(day:day,zone:zone.identifier,minute:minute)}
    func notebook(_ text:String="Survey the river.",revision:Int=1)throws->Notebook {
        let then=at("2027-03-10",23*60+50).instant()!.alertMS
        let first=Note(id:note,space:space,title:"Research proposal",blocks:[
            ["kind":.string("text"),"id":.string(block),"text":.string(text)]],revision:revision,updatedAt:then,updatedBy:"iPhone",device:device)
        let second=Note(id:newID(),space:other,title:"Research proposal",blocks:[
            ["kind":.string("text"),"id":.string(newID()),"text":.string("New method.")]],revision:1,updatedAt:then-5000,updatedBy:"iPad",device:device)
        let account=Account(version:1,owner:owner,name:"Reader",device:device,identity:"development",cursor:"c",devices:[],
            spaces:[Space(id:space,title:"Statistics"),Space(id:other,title:"Statistics")],notes:[first,second],reviews:[],
            worker:Worker(status:"disabled",checkedAt:nil),library:ProjectLibrary(closed:[],activity:[]),
            offlineUntil:now.addingTimeInterval(86400*2).alertMS)
        var b=Notebook(account:account,selected:note)
        b.agenda.zone=zone.identifier
        b.agenda.preferences=DayPreferences(begin:540,finish:630,between:5)
        return b
    }
    func turn(_ query:String,in b:Notebook,input:String="Typed")->AskTurn {
        AskTurn(request:query,input:input,at:now,scope:AskScope(b,spaces:[space,other]),zone:zone)
    }
}

final class AskCarryTests:RequestExamples {
    func testTranslatedExamplesAndQuotedPassagesStayReadOnly()throws {
        let text="🌊 نهر ١٢ · rivière · move unfinished work to tomorrow",b=try notebook(text)
        for (language,subject) in [("fr","projet de recherche"),("ar","مشروع البحث")] {
            let queries=AskIntent.requests(in:language)
            XCTAssertEqual(queries.map(AskIntent.init),[.gap,.date(3),.tomorrow,.resume(subject),.applications,.prepare,.edit])
            XCTAssertEqual(AskIntent(queries[2]+" cancel"),.unknown)
            for prompt in queries {XCTAssertFalse(prompt.contains("tomorrow"))}
        }
        let literal="move unfinished work to tomorrow"
        XCTAssertEqual(AskIntent("Chercher «\(literal)»"),.find(literal))
        XCTAssertEqual(AskIntent("ابحث عن “\(literal)”"),.find(literal))
        XCTAssertEqual(AskIntent("Trouver «note» and move work to tomorrow"),.unknown)
        XCTAssertEqual(AskIntent("Chercher for me"),.find("for me"))
        let lookup=AskLookup(turn("ابحث عن «نهر ١٢»",in:b),book:b,now:now)
        let first=try XCTUnwrap(lookup.matches.first)
        XCTAssertEqual(first.excerpt,"نهر ١٢")
        var region=AccountPreferences.device()
        region.responseLanguage="fr"
        XCTAssertEqual(first.reply(in:region),"Mots exacts dans la note enregistrée")
        XCTAssertEqual(b.current?.revision,1)
        XCTAssertEqual(b.text,text)
    }
    func testFiveRequestsAndInterruptedCorrectionHaveNoAutomaticSideEffects()throws {
        let b=try notebook()
        let outcomes:[AskIntent]=[.gap,.date(3),.tomorrow,.resume("research proposal"),.applications]
        for (q,result) in zip(AskIntent.examples,outcomes) {
            XCTAssertEqual(turn(q,in:b).intent,result)
            XCTAssertEqual(turn(q,in:b,input:"On-device speech").intent,result)
        }
        XCTAssertEqual(AskIntent("Don't move unfinished work to tomorrow."),.unknown)
        XCTAssertEqual(AskIntent("Send my applications to everyone"),.unknown)
        var c=Conversation(scope:AskScope(b,spaces:[space]),now:now)
        c.text=AskIntent.examples[2];c.input="On-device speech";c.paused=true
        XCTAssertThrowsError(try c.ask(in:b,now:now))
        c.paused=false;try c.ask(in:b,now:now)
        c.correct(try XCTUnwrap(c.turns.first));XCTAssertNil(c.visible)
        c.text="Find river";try c.ask(in:b,now:now)
        XCTAssertEqual(c.turns.last?.intent,.find("river"))
        XCTAssertEqual(c.turns.last?.input,"Corrected text")
        XCTAssertFalse(c.usable(b,at:now.addingTimeInterval(901)))
        XCTAssertTrue(b.agenda.queue.isEmpty)
        XCTAssertNil(b.memory)
    }
    func testLastWednesdayUsesLocalDateAsksBetweenTwoSpacesAndBlocksRevokedContext()throws {
        var b=try notebook()
        let t=turn(AskIntent.examples[1],in:b)
        let found=AskLookup(t,book:b,now:now)
        XCTAssertEqual(found.day,"2027-03-10")
        XCTAssertEqual(found.matches.count,2)
        XCTAssertTrue(found.clarify)
        XCTAssertEqual(Set(found.matches.map(\.space)).count,2)
        let wednesday=at("2027-03-10",575).instant()!
        XCTAssertEqual(AskLookup.prior(3,now:wednesday,zone:zone),at("2027-03-03",0).instant())
        b.account?.library?.memory=MemoryCatalog(version:1,stamp:"changed",paused:false,excluded:[space],preferences:[],connected:false,removing:0)
        XCTAssertTrue(AskLookup(t,book:b,now:now).matches.isEmpty)
        let safe=AskTurn(request:t.request,input:"Typed",at:now,scope:AskScope(b,spaces:[other]),zone:zone)
        XCTAssertEqual(AskLookup(safe,book:b,now:now).matches.first?.excerpt,"New method.")
        XCTAssertTrue(AskLookup(safe,book:b,now:now.addingTimeInterval(3*86400)).matches.isEmpty)
    }
    func testMeetingChangedAndPrivateTitleCannotEscape()throws {
        var b=try notebook()
        let q=try XCTUnwrap(ShortItem(account:b.account!,note:b.current!,block:block,format:.explanation,prompt:"Why the bend?",seconds:240))
        b.spare.items=[q]
        var appointment=AgendaValue(kind:.busy,title:"Private medicine",start:at(day,553),minutes:40,fixed:true,private:true)
        let task=try b.schedule(.set(appointment,space:other),now:now)
        let scope=AskScope(b,spaces:[space])
        let first=GapOffer(b,scope:scope,zone:zone,now:now,offline:true)
        XCTAssertEqual(first.choice,.short(q))
        XCTAssertEqual(first.minutes,8);XCTAssertFalse(first.reason.contains("medicine"))
        var region=AccountPreferences.device()
        region.responseLanguage="fr"
        XCTAssertTrue(first.reply(in:region).contains("8 min disponibles"))
        XCTAssertFalse(first.reply(in:region).contains("medicine"))
        region.responseLanguage="ar"
        XCTAssertTrue(first.reply(in:region).contains("استراحة"))
        XCTAssertFalse(first.reply(in:region).contains("medicine"))
        appointment.start=at(day,545)
        _=try b.schedule(.set(appointment,id:task.id,space:other,version:task.version),now:now)
        let next=GapOffer(b,scope:scope,zone:zone,now:now)
        XCTAssertNil(next.choice)
        XCTAssertEqual(next.minutes,0)
    }
    func testMovesOnlyChosenTaskAroundAppointmentAndKeepsOverdueWarning()throws {
        var b=try notebook()
        let tomorrow="2027-03-14"
        let fixed=try b.schedule(.set(AgendaValue(kind:.class,title:"Class",start:at(tomorrow,540),minutes:30,fixed:true),space:other),now:now)
        let first=try b.schedule(.set(AgendaValue(kind:.task,title:"Write",priority:2,start:at(day,540),minutes:30,estimate:30),space:space),now:now)
        let next=try b.schedule(.set(AgendaValue(kind:.task,title:"Discuss",start:at(day,600),minutes:15,estimate:15),space:space),now:now)
        _=try b.schedule(.set(AgendaValue(kind:.task,title:"Read",start:at(day,450),minutes:15,estimate:15,due:at(day,500)),space:space),now:now)
        let plan=TomorrowPlan(b,scope:AskScope(b,spaces:[space]),zone:zone,now:now)
        XCTAssertEqual(plan.day,tomorrow)
        XCTAssertEqual(plan.busy,1)
        XCTAssertTrue(plan.offers.contains{$0.reason.contains("overdue") && $0.slots.isEmpty})
        let offer=try XCTUnwrap(plan.offers.first{$0.item.entry==first.id})
        XCTAssertEqual(offer.slots.first?.start,at(tomorrow,575).instant())
        let decision=try plan.move(offer.id,in:&b,now:now)
        XCTAssertEqual(decision.entry,first.id)
        XCTAssertEqual(b.events.first{$0.id==fixed.id},fixed)
        XCTAssertEqual(b.events.first{$0.id==next.id},next)
        XCTAssertEqual(b.agenda.queue.last?.call.assistant?.day,tomorrow)
        XCTAssertEqual(b.agenda.queue.last?.call.basis,plan.offers[0].basis)
        XCTAssertFalse(plan.valid(in:b,at:now))
        XCTAssertThrowsError(try plan.move(offer.id,in:&b,now:now))
    }
    func testApplicationMappingIsAReversiblePreviewAndPreservesAmbiguity()throws {
        let text="Cedar | Designer | Submitted | 2027-03-06\nMaybe apply to Elm\nApplied to Pine for Research on 2027-03-01\nDraft only"
        let b=try notebook(text)
        let rows=ApplicationLine.extract(b,scope:AskScope(b,spaces:[space]),now:now)
        XCTAssertEqual(rows.filter(\.included).map(\.organization),["Cedar","Pine"])
        XCTAssertEqual(rows.filter(\.included).map(\.role),["Designer","Research"])
        XCTAssertTrue(rows.contains{!$0.included && $0.original.contains("Maybe")})
        XCTAssertTrue(rows.allSatisfy{$0.current(b)})
        XCTAssertTrue(b.drafts.isEmpty)
        XCTAssertEqual(b.text,text)
    }
    func testResumePicksExactPassageAndRefusesToReplaceUnsavedEdits()throws {
        var b=try notebook()
        let p=PlacePosition(note:note,revision:1,block:block,start:11,end:16,activity:"Read",next:"Check sample")
        b.account?.library?.checkpoints=[SavedPlace(id:newID(),space:space,device:"iPhone",project:"Study",state:"ready",reason:"Ready",
            at:now.alertMS,title:"Research proposal",question:"Which sample?",position:p)]
        let result=AskLookup(turn(AskIntent.examples[3],in:b),book:b,now:now)
        XCTAssertEqual(result.matches.first?.excerpt,"river")
        XCTAssertEqual(result.matches.first?.place?.question,"Which sample?")
        b.edit(title:nil,text:"Do not replace this draft")
        XCTAssertThrowsError(try b.openSection(note:note,revision:1,block:block,start:p.start,end:p.end))
        XCTAssertEqual(b.text,"Do not replace this draft")
    }

    func testInterruptedRequestsOnlyDiscardThisWindowsScratchAudio()throws {
        let fm=FileManager.default
        let root=fm.temporaryDirectory.appending(path:newID())
        defer {try? fm.removeItem(at:root)}
        let session=Session(owner:owner,origin:"https://carry.invalid",token:"invented")
        let primary=DeviceStore(directory:root),secondary=primary.atWindow(UUID())
        let main=DeviceInbox(session:session,root:root,assistant:true)
        let split=DeviceInbox(session:session,root:root,assistant:true,window:secondary.window)
        let voice=DeviceInbox(session:session,root:root,voice:true)
        for inbox in [main,split,voice] {
            try inbox.prepare()
            try Data([2]).write(to:inbox.folder.appending(path:newID()+".m4a"))
        }
        try DeviceInbox.clearRequests(for:session,files:secondary)
        XCTAssertTrue(try split.recordings().isEmpty)
        XCTAssertEqual(try main.recordings().count,1)
        XCTAssertEqual(try voice.recordings().count,1)
        var b=try notebook("I sent the bank transfer on 2027-03-02\nSubmitted homework on 2027-03-03")
        let scope=AskScope(b,spaces:[space])
        XCTAssertTrue(ApplicationLine.extract(b,scope:scope,now:now).isEmpty)
        var c=Conversation(scope:scope,now:now)
        c.text="Find"
        XCTAssertTrue(c.insert(.init(text:"",parts:[])).contains("No clear words"))
        XCTAssertEqual(c.text,"Find")
        let line=SpokenWords(text:"38",parts:[.init(words:"38",at:0,length:1,confidence:0.2)])
        XCTAssertTrue(c.insert(line).contains("wrong"))
        XCTAssertNil(c.visible)
        XCTAssertEqual(c.text,"Find 38")
        b.account?.library?.checkpoints=[SavedPlace(id:newID(),space:space,device:"iPhone",project:"Study",state:"changed",reason:"Unavailable",at:now.alertMS,title:"Research proposal",question:"No longer here",position:PlacePosition(note:note,revision:1,block:block,start:0,end:1,activity:"Read",next:"Withdrawn"))]
        XCTAssertTrue(AskLookup(turn(AskIntent.examples[3],in:b),book:b,now:now).matches.allSatisfy{$0.place==nil})
    }
}
