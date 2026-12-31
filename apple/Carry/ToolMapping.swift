import Foundation

enum ToolFamily {
    static let all=[
        "coursework","training","tutoring","orders","exams","invoices",
        "production","expenses","packing","applications","list"
    ]
    static func label(_ k:String)->String {
        switch k {
        case "coursework":return "Assignments"
        case "training":return "Training log"
        case "tutoring":return "Lesson register"
        case "orders":return "Orders and capacity"
        case "exams":return "Exam practice"
        case "invoices":return "Invoice drafts"
        case "production":return "Shot list"
        case "expenses":return "Expenses"
        case "packing":return "Packing checklist"
        case "applications":return "Application tracker"
        default:return "Custom list"
        }
    }
    static func suggest(_ raw:String)->String? {
        let words=Set(AskIntent.words(raw))
        let clues:[(String,[String])]=[
            ("tutoring",["tutoring","attendance","lesson","lessons","paired","credits"]),
            ("applications",["application","applications","internships","internship"]),
            ("training",["workout","training","reps","sets","squats"]),
            ("exams",["exam","exams","midterm","revision"]),
            ("coursework",["assignments","assignment","coursework","prerequisite","submission","homework"]),
            ("orders",["orders","order","slots","pickups","capacity","baking"]),
            ("invoices",["invoice","invoices","client","deliverables"]),
            ("production",["storyboard","production","drafts","shots","take"]),
            ("expenses",["expense","expenses","receipts","costs","receipt"]),
            ("packing",["packing","outfit","garment","outfits","jacket","trip"]),
            ("list",["list","checklist","counter","tool","tracker"])
        ]
        return clues.first{!words.isDisjoint(with:$0.1)}?.0
    }
    static func reason(_ k:String)->String {
        switch k {
        case "coursework":return "Link each assignment to its prerequisite and see what’s ready to submit."
        case "training":return "Compare planned repetitions with what you actually did."
        case "tutoring":return "Separate purchases and attendance, then count credits for each student."
        case "orders":return "Check requests against capacity and overlapping pickups. Nothing is promised."
        case "exams":return "Place missed concepts into review time while keeping exam dates fixed."
        case "invoices":return "Group approved work by client and currency. Keep each invoice as a draft."
        case "production":return "Match approved takes to the shots needed by each draft."
        case "expenses":return "Add only confirmed amounts in the same category and currency."
        case "packing":return "Check what each piece covers and find the fewest available replacements."
        case "applications":return "Keep the organization, role, date and status from each application."
        default:return "Use one record per line. Add your own fields, totals and controls."
        }
    }
}

struct ToolCandidate:Identifiable,Equatable,Codable {
    var row:ToolRow
    var include:Bool
    var hint:String?
    var id:String {row.id}
}
struct ToolDraft:Identifiable,Equatable,Codable {
    var id=newID()
    var space:String
    var sources:[ToolAnchor]
    var book:ToolBook
    var candidates:[ToolCandidate]
    var skipped:Int=0
    var chosen:ToolBook {
        var copy=book
        copy.rows=candidates.filter(\.include).map(\.row)
        return copy
    }
    var excluded:Int {skipped+candidates.filter{!$0.include}.count}
    var unchanged:Bool {candidates.allSatisfy{!$0.include}}
    func current(_ b:Notebook)->Bool {
        b.toolAccess(space,sources:sources) && sources.allSatisfy{b.note($0.note)?.revision==$0.revision && b.draft($0.note)==nil}
    }
    static func applications(_ lines:[ApplicationLine],in b:Notebook,zone:String)throws->Self {
        guard let first=lines.first,Set(lines.map(\.space)).count==1,
              lines.allSatisfy({$0.current(b) && $0.valid && $0.original.utf16.count<=1000}) else {
            throw ToolIssue(message:"Choose valid applications from one project and check the source again.")
        }
        let book=try ToolRuntime.blank("applications",zone:zone)
        var seen=Set<String>(),anchors=[ToolAnchor]()
        let candidates=lines.map{item->ToolCandidate in
            if seen.insert(item.note).inserted,let n=b.note(item.note) {anchors.append(ToolAnchor(n))}
            let source=ToolSource(note:item.note,revision:item.revision,block:item.block,phrase:item.original)
            let row=ToolRow(day:item.date.isEmpty ? book.day():item.date,rule:1,cells:[
                "name":item.organization,"role":item.role,"status":item.status,"submitted":item.date],source:source)
            return ToolCandidate(row:row,include:true)
        }
        guard anchors.count<=12 else {throw ToolIssue(message:"Select applications from up to twelve notes per tracker.")}
        return Self(space:first.space,sources:anchors,book:book,candidates:candidates)
    }
    static func from(_ note:Note,kind:String,zone:String,block:String?=nil,now:Date=Date())throws->Self {
        let book=try ToolRuntime.blank(kind,zone:zone)
        let day=book.day(now)
        var items=[ToolCandidate](),skipped=0,seen=Set<String>()
        for p in note.blocks where block==nil || p.key==block {
            var headers=[String?]()
            for part in ApplicationLine.lines(p) {
                let raw=part.raw.trimmingCharacters(in:.whitespacesAndNewlines)
                guard !raw.isEmpty else {continue}
                guard raw.utf16.count<=1000,items.count<160 else {skipped+=1;continue}
                let src=ToolSource(note:note.id,revision:note.revision,block:p.key,phrase:raw)
                let cols=(part.fields.count>1 ? part.fields:raw.components(separatedBy:"|")).map{$0.trimmingCharacters(in:.whitespacesAndNewlines)}
                if headers.isEmpty && cols.count>1 {
                    let keys=cols.map{word->String? in
                        let value=word.lowercased().replacingOccurrences(of:" ",with:"_")
                        if ["date","day"].contains(value) {return "day"}
                        return book.fields.first{!$0.computed && ($0.id==value || $0.label.lowercased()==word.lowercased())}?.id
                    }
                    if keys.compactMap({$0}).count>=2 && Set(keys.compactMap{$0}).count==keys.compactMap({$0}).count {
                        headers=keys
                        continue
                    }
                }
                let rows=Self.extract(book,source:src,parts:cols,headers:headers,day:day)
                for var item in rows {
                    if items.count>=160 {skipped+=1;break}
                    let key=item.row.day+"|"+item.row.cells.sorted{$0.key<$1.key}.map{$0.key+"="+$0.value.lowercased()}.joined(separator:"|")
                    if !seen.insert(key).inserted {
                        item.hint="Possible duplicate. Compare the original line before including it."
                        item.include=false
                    }
                    items.append(item)
                }
            }
        }
        if kind=="coursework" {
            for i in items.indices {
                guard let text=items[i].row.cells["requires"],!text.isEmpty else {continue}
                let related=items.filter{$0.row.label.caseInsensitiveCompare(text) == .orderedSame}
                if related.count==1,related[0].id != items[i].id {
                    items[i].row.cells["requires"]=related[0].id
                } else {
                    items[i].hint="Choose the prerequisite for “"+text+"”."
                    items[i].row.cells.removeValue(forKey:"requires")
                    items[i].include=false
                }
            }
        }
        return Self(space:note.space,sources:[ToolAnchor(note)],book:book,candidates:items,skipped:skipped)
    }
    private static func extract(_ book:ToolBook,source:ToolSource,parts:[String],headers:[String?],day:String)->[ToolCandidate] {
        let text=source.phrase.trimmingCharacters(in:.whitespacesAndNewlines)
        let raw=text.replacingOccurrences(of:#"^(?:[-*•]\s*|\d+[.)]\s+)"#,with:"",options:.regularExpression)
        let date=raw.firstMatch(of:#/\b\d{4}-\d{2}-\d{2}\b/#).map{String($0.output)}
        func candidate(_ values:[String:String],at:String?=nil,warning:String?=nil)->ToolCandidate {
            var row=book.newRow(at ?? day)
            row.source=source
            row.cells.merge(values){_,b in b}
            let missing=book.fields.filter{$0.required && !$0.computed && (row.cells[$0.id] ?? "").isEmpty}
            let incomplete=missing.isEmpty ? nil:"Fill in "+missing.map(\.label).joined(separator:", ")+"."
            let invalid=[row.day,row.cells["due"],row.cells["exam"],row.cells["submitted"]].compactMap{$0}.contains {s in
                !s.isEmpty && Calendar.civil.fromDay(s).map{Calendar.civil.dayKey($0)==s} != true
            }
            let hint=warning ?? incomplete ?? (invalid || text.contains("?") ? "Check the date and wording.":nil)
            return ToolCandidate(row:row,include:hint==nil,hint:hint)
        }
        if parts.count>1 {
            let keys:[String?]=headers.isEmpty ? book.fields.filter{!$0.computed}.map(\.id):headers
            var cells=[String:String](),at=day
            for (key,part) in zip(keys,parts) {
                guard let key else {continue}
                if key=="day" {at=part;continue}
                guard let field=book.fields.first(where:{$0.id==key}) else {continue}
                if field.type=="flag" {
                    if ["yes","true","1","done","submitted","approved","confirmed","x"].contains(part.lowercased()){cells[key]="yes"}
                    else if ["no","false","0","open","unconfirmed","pending"].contains(part.lowercased()) {cells[key]="no"}
                    else {cells[key]=part}
                } else {cells[key]=field.choices?.first{$0.lowercased()==part.lowercased()} ?? part}
            }
            if book.kind=="applications" && headers.isEmpty && parts.count==4 {
                cells["status"]=parts[2];cells["submitted"]=parts[3]
            }
            let uncertain=parts.count != keys.count || keys.contains(where:{$0==nil}) ||
                book.fields.contains(where:{$0.required && !$0.computed && cells[$0.id]==nil})
            return [candidate(cells,at:at,warning:uncertain ? "Check the column order and missing values.":nil)]
        }
        switch book.kind {
        case "tutoring":
            if let m=raw.firstMatch(of:#/(?i)^(.+?)\s+(?:paid for|purchased|bought)\s+(\w+)\s+(?:lessons?|credits?|sessions?)(?:\s+and\s+(?:has\s+)?(?:attended|used|completed)\s+(\w+)(?:\s+(?:lessons?|sessions?))?)?[.!]?\s*$/#),
               let count=number(String(m.2)) {
                let name=String(m.1)
                var result=[candidate(["name":name,"event":"Paid","quantity":count])]
                if let completed=m.3 {
                    guard let n=number(String(completed)) else {return [candidate(["name":name,"event":"Paid","quantity":count],warning:"Check how many lessons were attended.")]}
                    if n != "0" {result.append(candidate(["name":name,"event":"Single","quantity":n]))}
                }
                return result
            }
            if let match=raw.firstMatch(of:#/(?i)^(.+?)\s+(?:attended|completed)\s+(\w+)\s+(paired|single)\s+lessons?/#),
               let n=number(String(match.2)) {
                return [candidate(["name":String(match.1),"event":String(match.3).capitalized,"quantity":n],at:date)]
            }
        case "coursework":
            let value=raw.replacingOccurrences(of:#"(?i)\s+(?:due\s+)?\d{4}-\d\d-\d\d\.?$"#,with:"",options:.regularExpression)
            let parts=value.replacingOccurrences(of:#"(?i)\s+(?:requires|after|depends on)\s+"#,with:"|",options:.regularExpression).components(separatedBy:"|")
            let done=value.lowercased().hasPrefix("[x]")
            let name=(parts.first ?? "").replacingOccurrences(of:#"^\[[xX ]\]\s*"#,with:"",options:.regularExpression)
            var c=["name":name,"done":done ? "yes":"no"]
            c["requires"]=parts.count==2 ? parts.last:nil;c["due"]=date
            return [candidate(c,warning:parts.count>2 ? "Choose one prerequisite.":nil)]
        case "training":
            if let m=raw.firstMatch(of:#/(?i)^(.+?)\s+(\d+)\s*[×x]\s*(\d+)(?:\s*(?:to|→|actual|instead)\s*(\d+)\s*[×x]\s*(\d+))?/#) {
                return [candidate(["name":String(m.1),"plan_sets":String(m.2),"plan_reps":String(m.3),
                                   "sets":String(m.4 ?? m.2),"reps":String(m.5 ?? m.3)],at:date)]
            }
        case "expenses":
            if let m=raw.firstMatch(of:#/^(.+?)\s+([A-Z]{3})\s+(-?\d+(?:\.\d{1,4})?)(?:\s+(.+))?$/#) {
                return [candidate(["name":String(m.1),"category":m.4.map(String.init) ?? "Other","currency":String(m.2),
                                   "amount":String(m.3),"confirmed":"no"],at:date)]
            }
        case "applications":
            if let m=raw.firstMatch(of:#/(?i)^(?:I )?(?:applied|submitted an application) to (.+?)(?: for (.+?))?(?: on (\d{4}-\d\d-\d\d))?\.?$/#) {
                return [candidate(["name":String(m.1),"role":m.2.map(String.init) ?? "","submitted":date ?? "",
                                   "status":"Submitted"],at:date,warning:date==nil ? "Check the submission date.":nil)]
            }
        case "list":return [candidate(["name":raw,"quantity":"1","done":"no"])]
        default:break
        }
        return [candidate(["name":String(raw.prefix(120))],warning:"Choose the values for this line. It starts outside the tool.")]
    }
    static func number(_ value:String)->String? {
        if let n=Int(value),n>=0 {return String(n)}
        let digits=["zero","one","two","three","four","five","six","seven","eight","nine","ten","eleven","twelve"]
        return digits.firstIndex(of:value.lowercased()).map{String($0)}
    }
}
