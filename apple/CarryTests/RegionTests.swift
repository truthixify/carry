import XCTest
@testable import Carry

final class RegionTests:XCTestCase {
    private func region(_ language:String="fr",zone:String="Europe/Paris",clock:String="h23")->AccountPreferences {
        AccountPreferences(displayName:"Léa",language:language,zone:zone,weekStarts:"Sunday",dateFormat:"long",
                           systemLanguage:false,clock:clock,transcription:"es")
    }
    func testCaptureUsesInterfaceLanguageAndZoneWithoutChangingTheSource() {
        let paris=region(),dubai=region("ar",zone:"Asia/Dubai")
        XCTAssertEqual(paris.captureTerm("file"),"Fichier")
        XCTAssertEqual(dubai.captureTerm("file"),"ملف")
        XCTAssertEqual(paris.captureTerm("picked"),"Sélectionné")
        XCTAssertEqual(dubai.label("Synced"),"تمت المزامنة")
        XCTAssertEqual(paris.captureTerm("Relevé à النزول"),"Relevé à النزول")
        XCTAssertTrue(paris.captureTime(0).contains("01:00"))
        XCTAssertNotEqual(paris.captureTime(0),dubai.captureTime(0))
    }
    func testReplyLanguageIsIndependentAndLegacyAccountsKeepEnglish()throws {
        var choice=region()
        XCTAssertEqual(choice.replies.language,"en")
        choice.responseLanguage="ar"
        XCTAssertEqual(choice.replies.direction,.rightToLeft)
        XCTAssertEqual(choice.replies.label("Exact words in the saved note"),"الكلمات نفسها في الملاحظة المحفوظة")
        XCTAssertEqual(choice.language,"fr")
        XCTAssertEqual(choice.direction,.leftToRight)
        XCTAssertEqual(choice.transcription,"es")
        let restored=try JSONDecoder().decode(AccountPreferences.self,from:JSONEncoder().encode(choice))
        XCTAssertEqual(restored,choice)
        choice.responseLanguage="system"
        XCTAssertEqual(choice.replyRegion(system:Locale(identifier:"ar_KW")).language,"ar")
        XCTAssertEqual(choice.replyRegion(system:Locale(identifier:"fr_CA")).language,"fr")
        XCTAssertEqual(choice.replyRegion(system:Locale(identifier:"de_DE")).language,"en")
        choice.responseLanguage="de"
        XCTAssertEqual(choice.replies.language,"en")
        XCTAssertEqual(choice.replies.label("Unknown response"),"Unknown response")
    }
    func testStrokeCountSpokenInTheChosenLanguage() {
        XCTAssertEqual(region("en").strokeCount(1),"1 stroke")
        XCTAssertEqual(region("en").strokeCount(2),"2 strokes")
        XCTAssertEqual(region("fr").strokeCount(1),"1 trait")
        XCTAssertEqual(region("fr").strokeCount(3),"3 traits")
        XCTAssertEqual(region("ar").strokeCount(0),"لا خطوط")
        XCTAssertEqual(region("ar").strokeCount(2),"خطّان")
    }
    func testSystemDefaultAndExplicitLanguagesUseDifferentCalendarsAndSameInstant()throws {
        let stamp=try XCTUnwrap(ISO8601DateFormatter().date(from:"2027-04-07T15:05:00Z"))
        var chosen=region("en",zone:"UTC")
        XCTAssertTrue(chosen.time(stamp).contains("15:05"))
        chosen.clock="h12"
        XCTAssertTrue(chosen.time(stamp).contains("3:05"))
        XCTAssertFalse(chosen.time(stamp).contains("15:05"))
        let french=region()
        XCTAssertTrue(french.date(stamp).contains("avril"))
        XCTAssertEqual(french.direction,.leftToRight)
        let arabic=region("ar")
        XCTAssertEqual(arabic.direction,.rightToLeft)
        XCTAssertEqual(arabic.transcription,"es")
        let device=AccountPreferences.device()
        XCTAssertEqual(device.locale.language.languageCode,Locale.current.language.languageCode)
        XCTAssertEqual(AgendaStamp(stamp,zone:french.timeZone).instant(),stamp)
    }

    func testWeekLayoutAndTimezoneDoNotMoveARecurringDeadlineAcrossTheClockChange()throws {
        var book=Notebook()
        book.guestRegion=region(zone:"America/New_York")
        let first=AgendaStamp(day:"2027-03-07",zone:"America/New_York",minute:9*60)
        let value=AgendaValue(kind:.class,title:"Reeds · قصب",start:first,minutes:60,fixed:true,
                              rule:AgendaRule(frequency:.weekly,weekdays:[7],count:3))
        let series=try book.schedule(.set(value,space:AgendaStore.local))
        var view=AgendaSelection(book)
        let initial=try XCTUnwrap(series.occurrence(0,in:view.zone))
        let after=try XCTUnwrap(series.occurrence(1,in:view.zone))
        XCTAssertEqual(after.when.timeIntervalSince(initial.when),167*3600)
        view.mode = .week;view.day="2027-03-14"
        XCTAssertEqual(view.dates.count,7)
        XCTAssertEqual(view.column(view.focus),0)
        XCTAssertEqual(view.range.duration,167*3600)
        view.region.weekStarts="Saturday"
        XCTAssertEqual(view.column(view.focus),1)
        XCTAssertEqual(view.calendar.dayKey(view.range.start),"2027-03-13")
        view.region.weekStarts="Monday"
        XCTAssertEqual(view.column(view.focus),6)
        view.zone=try XCTUnwrap(TimeZone(identifier:"Asia/Tokyo"))
        let switched=try XCTUnwrap(series.occurrence(1,in:view.zone))
        XCTAssertEqual(switched.id,after.id)
        XCTAssertEqual(switched.when,after.when)
        XCTAssertEqual(switched.original,after.original)
        XCTAssertEqual(switched.end,after.end)
    }

    func testDecimalCommaMixedDigitsAndUnitPreserveTheSameCalculation()throws {
        let fr=Locale(identifier:"fr_FR"),ar=Locale(identifier:"ar_EG")
        let number=RegionalNumber.canonical("١٢,٥٠",locale:fr)
        XCTAssertEqual(number,"12.50")
        XCTAssertEqual(RegionalNumber.canonical("١٢٫٥٠",locale:ar),number)
        XCTAssertEqual(RegionalNumber.editing(number,locale:fr),"12,50")
        XCTAssertTrue(RegionalNumber.display(number,unit:"USD",locale:fr).contains("12,50"))
        XCTAssertTrue(RegionalNumber.display(number,unit:"USD",locale:fr).contains("USD"))
        XCTAssertTrue(RegionalNumber.display("0.0001",unit:"kg",locale:fr).contains("0,0001 kg"))
        var book=try ToolRuntime.blank("list",zone:"Europe/Paris")
        book.fields.append(ToolField(id:"rate",label:"Tarif",type:"decimal"))
        book.fields.append(ToolField(id:"total",label:"Total",type:"decimal",computed:true))
        book.policies[0].formulas["total"]="times(quantity,rate)"
        book.rows=[ToolRow(day:"2027-03-28",rule:1,cells:["name":"Récolte ١٢,٥٠","quantity":"2","done":"no","rate":number])]
        let expected=try book.report()
        XCTAssertEqual(expected.rows[0].cells["total"],"25")
        let raw=try XCTUnwrap(expected.rows[0].cells["name"])
        let name=try XCTUnwrap(book.fields.first{$0.id=="name"})
        XCTAssertEqual(book.display(raw,field:name,row:book.rows[0],locale:ar),"Récolte ١٢,٥٠")
        let source=SavedTool(id:newID(),space:newID(),state:"active",version:2,schema:1,rule:1,sources:[],
                             book:book,report:expected,history:[])
        let translated=try ToolSummary(tool:source,region:region("fr",zone:"America/Los_Angeles"))
        XCTAssertTrue(translated.text.contains("Récolte ١٢,٥٠"))
        XCTAssertTrue(translated.text.contains("Tarif · 12,50"))
        XCTAssertTrue(translated.text.contains("28 mars 2027"))
        XCTAssertEqual(try book.report(),expected)
        for ambiguous in ["1.234,56","١٢٬٣٤","12,500.00","1 2,5","2²","2,00000"] {
            book.rows[0].cells["rate"]=RegionalNumber.canonical(ambiguous,locale:fr)
            XCTAssertThrowsError(try book.report())
        }
    }

    func testChangingDraftLanguagePreservesItsSourceAmountAndSelectionOnDisk()throws {
        let folder=FileManager.default.temporaryDirectory.appending(path:newID())
        defer {try? FileManager.default.removeItem(at:folder)}
        let store=DeviceStore(directory:folder)
        var book=Notebook()
        book.add(title:"École · قلم",text:"١٢٫٥٠ EUR, lundi")
        let note=try XCTUnwrap(book.selected)
        book.drafts[0].write.source=["url":"https://example.org/river","excerpt":"Mesure 2,50 · ماء"]
        book.selections[note]=Selection(start:3,length:4)
        let original=book.drafts[0].write
        for language in ["fr","ar","en"] {
            book.guestRegion=region(language)
            try store.write(book,session:nil)
            book=try store.read(nil)
            XCTAssertEqual(book.region.language,language)
            XCTAssertEqual(book.selected,note)
            XCTAssertEqual(book.selections[note],Selection(start:3,length:4))
            XCTAssertEqual(book.drafts[0].write,original)
        }
    }

    func testAppLabelsAndPluralFormsFollowTheSelectedLanguage(){
        let french=region(),arabic=region("ar")
        XCTAssertEqual(french.label("Sign in"),"Se connecter")
        XCTAssertEqual(arabic.label("Sign in"),"تسجيل الدخول")
        XCTAssertEqual(french.label("Note text"),"Texte de la note")
        XCTAssertEqual(arabic.label("New note"),"ملاحظة جديدة")
        XCTAssertTrue(french.pending(1).contains("décision en attente"))
        XCTAssertTrue(french.pending(3).contains("décisions en attente"))
        XCTAssertTrue(arabic.pending(2).contains("قراران"))
        XCTAssertTrue(arabic.pending(4).contains("قرارات"))
    }
}
