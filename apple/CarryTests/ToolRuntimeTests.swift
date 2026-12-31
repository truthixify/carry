import XCTest
@testable import Carry

final class ToolRuntimeTests:XCTestCase {
    private struct Example:Decodable {
        let kind:String
        let rows:[[String:String]]
        let control:[Int]
        let totals,notes,after,expected:[String]
    }
    private let day="2028-02-29"
    private func check(_ output:ToolReport,_ notes:[String],_ totals:[String],_ family:String){
        XCTAssertEqual(output.totals.map(\.value),totals,family)
        let messages=output.advice+output.rows.flatMap(\.notes)
        for note in Set(notes) {
            XCTAssertEqual(messages.filter{$0==note}.count,notes.filter{$0==note}.count,family+" · "+note)
        }
    }
    func testControlsInAllFamiliesAndPortableCopies()throws {
        let url=try XCTUnwrap(Bundle(for:Self.self).url(forResource:"tools",withExtension:"json"))
        let examples=try JSONDecoder().decode([Example].self,from:Data(contentsOf:url))
        XCTAssertEqual(Set(examples.map(\.kind)).count,11)
        for item in examples {
            var b=try ToolRuntime.blank(item.kind,zone:"Africa/Lagos")
            for var cells in item.rows {
                if cells["requires"]=="@0" {cells["requires"]=b.rows.first?.id}
                b.rows.append(ToolRow(day:day,rule:1,cells:cells))
            }
            if b.kind=="tutoring" {
                let formula=#"unit(if(eq(event,"Single"),times(-1,quantity),if(eq(event,"Paired"),times(-0.5,quantity),quantity)),"credits")"#
                b.policies.append(ToolPolicy(version:2,from:day,formulas:["credits":formula]))
            }
            let before=try b.report()
            check(before,item.notes,item.totals,b.kind)
            let row=b.rows[item.control[0]]
            let acted=try b.control(item.control[1],row:row.id,on:day)
            let report=try acted.report()
            check(report,item.after,item.expected,b.kind)
            if b.kind=="tutoring" {XCTAssertEqual(acted.rows.map(\.rule),[1,1,2])}
            if b.kind=="applications" {XCTAssertEqual(acted.rows.first?.cells["status"],"Submitted")}
            if b.kind=="training" {XCTAssertEqual(acted.rows.first?.cells["plan_reps"],"10")}
            if b.kind=="orders" {XCTAssertEqual(acted.rows.prefix(2),b.rows.prefix(2))}
            XCTAssertEqual(try b.report(),before)
            let restored=try JSONDecoder().decode(ToolBook.self,from:JSONEncoder().encode(acted))
            XCTAssertEqual(try restored.report(),report)
        }
    }
    func testDecimalRoundingMissingAndLocalDateBoundary()throws {
        var b=try ToolRuntime.blank("list",zone:"America/Los_Angeles")
        let boundary=try XCTUnwrap(ISO8601DateFormatter().date(from:"2028-03-01T08:00:00Z"))
        XCTAssertEqual(b.day(boundary.addingTimeInterval(-1)),day)
        XCTAssertEqual(b.day(boundary),"2028-03-01")
        b.rows=[ToolRow(day:day,rule:1,cells:["name":"Outside account words remain ordinary text","quantity":"0","done":"no"])]
        b.fields.append(ToolField(id:"maybe",label:"Optional",type:"decimal"))
        for (key,formula,expected) in [
            ("tax","round(times(-1.005,1),2)","-1.01"),
            ("third","divide(1,3)","0.3333"),
            ("half","times(0.0001,0.5)","0.0001"),
            ("zero","fallback(quantity,25)","0"),
            ("missing","fallback(maybe,25)","25"),
            ("later","shift(day,1)","2028-03-01")
        ] {
            b.fields.append(ToolField(id:key,label:key,type:key=="later" ? "date":"decimal",required:true,computed:true))
            b.policies[0].formulas[key]=formula
            XCTAssertEqual(try b.report().rows.first?.cells[key],expected,key)
        }
        b.rows[0].day="2027-02-29"
        XCTAssertThrowsError(try b.report()) {error in XCTAssertEqual((error as? ToolIssue)?.field,"day")}
    }
    func testFailuresIdentifyInputsAndKeepOriginal()throws {
        var b=try ToolRuntime.blank("list",zone:"UTC")
        b.rows=[ToolRow(day:day,rule:1,cells:["name":"Small","quantity":"2","done":"no"])]
        let old=try b.report()
        for bad in ["plus(1,bad)",#"plus(unit(1,"EUR"),unit(2,"USD"))"#,"divide(1,0)","send(quantity)","quantity;run()"] {
            var proposal=b
            proposal.fields.append(ToolField(id:"bad",label:"Change",type:"decimal",computed:true))
            proposal.policies[0].formulas["bad"]=bad
            XCTAssertThrowsError(try proposal.report()) {error in XCTAssertEqual((error as? ToolIssue)?.field,"bad")}
            XCTAssertEqual(try b.report(),old)
        }
    }
}
