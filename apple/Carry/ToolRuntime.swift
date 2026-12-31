import Foundation
import JavaScriptCore

struct ToolSource:Codable,Equatable {
    let note:String
    let revision:Int
    let block,phrase:String
}
struct ToolField:Codable,Equatable,Identifiable {
    var id,label,type:String
    var required=false
    var computed=false
    var unit,unitFrom:String?
    var choices:[String]?
    var number:Bool {["integer","decimal","money"].contains(type)}
    func unit(in row:ToolRow)->String {unitFrom.flatMap{row.cells[$0]} ?? unit ?? ""}
}
struct ToolPolicy:Codable,Equatable,Identifiable {
    var version:Int
    var from:String
    var formulas:[String:String]
    var cancels:Int?
    var id:Int {version}
}
struct ToolRow:Codable,Equatable,Identifiable {
    var id=newID()
    var version=1
    var day:String
    var rule:Int
    var cells:[String:String]
    var source:ToolSource?
    var label:String {cells["name"] ?? "New record"}
}
struct ToolAction:Codable,Equatable {
    var label,kind,field:String
    var value:String?
}
struct ToolView:Codable,Equatable {
    var label,style,sort:String
    var descending=false
    var field,value:String?
}
struct ToolRollup:Codable,Equatable {
    var label,field:String
    var group:String?
}
struct ToolBook:Codable,Equatable {
    let format:Int
    var title:String
    let kind,zone:String
    var fields:[ToolField]
    var policies:[ToolPolicy]
    var rows:[ToolRow]
    var actions:[ToolAction]
    var views:[ToolView]
    var totals:[ToolRollup]
    var rule:Int {policies.last?.version ?? 0}
    var timeZone:TimeZone? {TimeZone(identifier:zone)}
    func day(_ date:Date=Date())->String {Calendar.agenda(timeZone ?? .gmt).dayKey(date)}
    func policy(on day:String)->Int {
        let cancelled=Set(policies.compactMap(\.cancels))
        return policies.last(where:{$0.cancels==nil && !cancelled.contains($0.version) && $0.from<=day})?.version ?? 0
    }
    func label(_ key:String)->String {key=="day" ? "Date":fields.first(where:{$0.id==key})?.label ?? key}
    func row(_ id:String)->ToolRow? {rows.first{$0.id==id}}
    func newRow(_ day:String?=nil)->ToolRow {
        var cells=[String:String]()
        for f in fields where !f.computed {
            if f.type=="flag" {cells[f.id]="no"}
            if f.type=="choice" {cells[f.id]=f.choices?.first}
        }
        let date=day ?? self.day()
        return ToolRow(day:date,rule:policy(on:date),cells:cells)
    }
    func display(_ raw:String,field:ToolField,row:ToolRow,locale:Locale?=nil)->String {
        if raw.isEmpty {return "Unknown"}
        if field.type=="link" {return self.row(raw)?.label ?? "Missing record"}
        if field.type=="flag" {return raw=="yes" ? "Yes":"No"}
        let unit=field.unit(in:row)
        if field.number,let locale {
            // Calculations normalize trailing zeroes. Preserve the precision
            // entered in editable fields without changing the reported value.
            let parts=field.computed ? []:(row.cells[field.id] ?? "").split(separator:".")
            let digits=parts.count==2 ? parts[1].count:0
            return RegionalNumber.display(raw,unit:unit,locale:locale,minimumDigits:digits)
        }
        return raw+(unit.isEmpty ? "":" "+unit)
    }
    func control(_ index:Int,row:String,on date:String,id:String=newID())throws->ToolBook {
        try ToolRuntime.book(.init(op:"control",book:self,row:row,index:index,day:date,id:id))
    }
    func report()throws->ToolReport {try ToolRuntime.report(self)}
}

struct ToolReport:Codable,Equatable {
    struct Line:Codable,Equatable,Identifiable {
        let id:String
        let cells:[String:String]
        let notes:[String]
    }
    struct Total:Codable,Equatable {
        let label,group,unit,value:String
        var name:String {group.isEmpty ? label:group+" · "+label}
        var amount:String {unit.isEmpty ? value:value+" "+unit}
        func amount(in locale:Locale)->String {RegionalNumber.display(value,unit:unit,locale:locale)}
    }
    struct Move:Codable,Equatable,Identifiable {
        let id,day:String
        var start,end,available:String?
        func moving(_ source:ToolRow)throws->ToolRow {
            guard id==source.id else {throw CarryIssue.unconfirmed}
            var r=source;r.day=day
            if let start,let end {r.cells["start"]=start;r.cells["end"]=end}
            if let available {r.cells["available"]=available}
            return r
        }
    }
    var moves:[Move]?
    let rows:[Line]
    let totals:[Total]
    let advice:[String]
    let dependencies:[String:[String]]
    func row(_ id:String)->Line? {rows.first{$0.id==id}}
}
struct ToolIssue:Error,LocalizedError,Codable,Equatable {
    var code="invalid"
    var message:String
    var field,row:String?
    var errorDescription:String? {message}
    func hint(_ book:ToolBook)->String {
        let record=row.flatMap{book.row($0)?.label}
        let key=field.map{book.label($0)}
        return [record,key,message].compactMap{$0}.joined(separator:" · ")
    }
    static let unavailable=ToolIssue(code:"unsupported",message:"This tool needs a compatible version of Carry. Keep the original file.")
}

enum ToolRuntime {
    private final class Package {}
    struct Input:Encodable {
        var op:String
        var book:ToolBook?
        var row:String?
        var index:Int?
        var day:String?
        var id:String?
        var kind,zone:String?
        var policy:ToolPolicy?
        var retroactive:Bool?
        var event:ToolEvent?
    }
    private struct Output:Decodable {
        let ok:Bool
        var book:ToolBook?
        var report:ToolReport?
        var issue:ToolIssue?
        var references:[String:[String]]?
    }
    private static let scripts:[String]? = {
        let bundles=[Bundle(for:Package.self),Bundle.main]+Bundle.allBundles.filter{
            $0.bundleIdentifier=="app.carrynotes.workspace.tests" || $0.bundleIdentifier=="app.carrynotes.workspace.recovery-tests"
        }
        for bundle in bundles {
            let texts=["tool-math","tool-kinds","tool-runtime"].compactMap{name->String? in
                guard let url=bundle.url(forResource:name,withExtension:"cjs") else {return nil}
                return try? String(contentsOf:url,encoding:.utf8)
            }
            if texts.count==3 {return texts}
        }
        return nil
    }()
    // Evaluate only the packaged files. A separate context with no native
    // bridge receives one JSON argument, including all user-entered text.
    private static func execute(_ request:Input)throws->Output {
        try autoreleasepool {
            if let book=request.book,book.timeZone==nil {
                throw ToolIssue(message:"Choose a valid time zone for the register.")
            }
            guard let scripts,let context=JSContext() else {throw ToolIssue.unavailable}
            for source in scripts {
                context.evaluateScript(source)
                guard context.exception==nil else {throw ToolIssue.unavailable}
            }
            let bytes=try JSONEncoder().encode(request)
            guard bytes.count<=2_048_000,let call=context.objectForKeyedSubscript("CarryTools"),
                  let raw=call.call(withArguments:[String(decoding:bytes,as:UTF8.self)])?.toString(),
                  context.exception==nil else {throw ToolIssue.unavailable}
            let result=try JSONDecoder().decode(Output.self,from:Data(raw.utf8))
            guard result.ok else {throw result.issue ?? ToolIssue.unavailable}
            return result
        }
    }
    static func blank(_ kind:String,zone:String)throws->ToolBook {
        guard TimeZone(identifier:zone) != nil else {throw ToolIssue(message:"Choose a valid time zone.")}
        return try book(.init(op:"blank",kind:kind,zone:zone))
    }
    static func tryControl(in book:ToolBook,index:Int,row:String,day:String,id:String)throws->(ToolBook,ToolReport) {
        let result=try execute(.init(op:"control",book:book,row:row,index:index,day:day,id:id))
        guard let next=result.book,let report=result.report else {throw ToolIssue.unavailable}
        return (next,report)
    }
    static func book(_ input:Input)throws->ToolBook {
        guard let b=try execute(input).book else {throw ToolIssue.unavailable}
        return b
    }
    static func references(_ book:ToolBook,rule:Int)throws->[String:[String]] {
        var definition=book
        definition.rows=[]
        guard let inputs=try execute(.init(op:"references",book:definition,index:rule)).references else {throw ToolIssue.unavailable}
        return inputs
    }
    static func report(_ book:ToolBook,review:Bool=false)throws->ToolReport {
        guard let output=try execute(.init(op:review ? "review":"calculate",book:book)).report else {throw ToolIssue.unavailable}
        return output
    }
}
