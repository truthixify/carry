import Foundation

// Notes supply values only. The submitted status and date need an explicit
// phrase or field before a row can be selected automatically.
struct ApplicationLine:Identifiable,Equatable {
    let note,space,block:String
    let revision,index:Int
    let original:String
    let title:String
    var organization,role,status,date:String
    var included:Bool
    let warning:String?
    var id:String {note+"/"+block+"/"+String(index)}
    var valid:Bool {
        !organization.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty &&
        [organization,role,status].allSatisfy{$0.utf16.count<=240} &&
        (date.isEmpty || Calendar.civil.fromDay(date).map{Calendar.civil.dayKey($0)==date}==true)
    }
    func current(_ b:Notebook)->Bool {
        guard let saved=b.note(note),b.draft(note)==nil,saved.revision==revision,saved.space==space,
              let paragraph=saved.blocks.first(where:{$0.key==block}),
              let row=Self.lines(paragraph).first(where:{$0.index==index}) else {return false}
        return row.raw==original
    }
    struct Source {let raw:String;let fields:[String];let index:Int}
    static func lines(_ paragraph:SectionBlock)->[Source] {
        let rows:[[String]]
        switch paragraph.kind {
        case "text":rows=paragraph.bodyText.components(separatedBy:.newlines).map{[$0]}
        case "list":rows=paragraph["items"]?.array.compactMap{$0.string.map{[$0]}} ?? []
        case "table":rows=paragraph["rows"]?.array.map{$0.array.compactMap(\.string)} ?? []
        default:rows=[]
        }
        return rows.enumerated().map{i,c in Source(raw:c.joined(separator:" | "),fields:c,index:i)}
    }
    static func extract(_ b:Notebook,scope:AskScope,now:Date=Date())->[ApplicationLine] {
        var output=[ApplicationLine]()
        for n in scope.notes(b,at:now) where b.draft(n.id)==nil {
            let named=AskIntent.words(n.title).contains(where:{["applications","internships","roles","jobs"].contains($0)})
            for p in n.blocks where scope.block==nil || p.key==scope.block {
                for row in lines(p) {
                    guard (3...2000).contains(row.raw.utf16.count) else {continue}
                    let words=Set(AskIntent.words(row.raw))
                    let labeled = !words.isDisjoint(with:["application","interview","internship","apply"])
                    let written=row.raw.range(of:#"(?i)^\s*(?:[-•*]\s*)?(?:i )?(?:applied|submitted (?:an? )?application) to\s+\S"#,options:.regularExpression) != nil
                    let fields=row.raw.components(separatedBy:CharacterSet(charactersIn:"|\t—–,;")).map{
                        $0.trimmingCharacters(in:.whitespacesAndNewlines).lowercased()
                    }
                    let structured=fields.count>1 && fields.contains(where:{["submitted","applied"].contains($0) || (($0=="sent") && (named || labeled))})
                    let sent=written || structured || ((named || labeled) && !words.isDisjoint(with:["applied","submitted","sent"]))
                    let pending = !words.isDisjoint(with:["draft","considering","maybe","apply","unsent","submit","pending","not","never","plan"])
                    guard named || sent || labeled,
                          !words.contains("status") || !words.contains("company") else {continue}
                    var values=row.fields
                    if values.count==1 {
                        for delimiter in [" | ","|","\t"," — "," – "," - ",", ","; "] where row.raw.contains(delimiter) {
                            values=row.raw.components(separatedBy:delimiter);break
                        }
                    }
                    let dates=row.raw.matches(of:#/\b[12]\d{3}-\d\d-\d\d\b/#).map{String($0.output)}
                    let date=dates.count==1 && !words.contains("deadline") ? dates[0]:""
                    var parts=values.map{$0.trimmingCharacters(in:.whitespacesAndNewlines)}.filter{field in
                        !field.isEmpty && !dates.contains(field) && !["submitted","sent","applied","interview","rejected","offer","draft","pending"].contains(field.lowercased())
                    }
                    var name=parts.isEmpty ? "":parts.removeFirst()
                    name=name.replacingOccurrences(of:#"(?i)^\s*(?:[-•*]\s*)?(?:(?:i )?(?:applied|submitted)(?: an? application)?(?: to)?\s*[:\-]?\s*)"#,with:"",options:.regularExpression)
                    let marker=name.range(of:" for ",options:.caseInsensitive)
                    var role=parts.first ?? ""
                    if let marker {
                        role=String(name[marker.upperBound...]);name=String(name[..<marker.lowerBound])
                    }
                    func cleaned(_ s:String)->String {
                        s.replacingOccurrences(of:#"(?i)\s+(?:(?:on|at)\s+)?\d{4}-\d\d-\d\d[.]?$"#,with:"",options:.regularExpression)
                            .trimmingCharacters(in:.whitespacesAndNewlines)
                    }
                    let org=cleaned(name)
                    let certain=(written || structured) && !pending && !org.isEmpty && !date.isEmpty && !row.raw.contains("?") && org.utf16.count<=120
                    let status=words.contains("rejected") ? "Rejected":words.contains("interview") ? "Interview":
                        words.contains("offer") ? "Offer":sent && !pending ? "Submitted":"Check"
                    var line=ApplicationLine(note:n.id,space:n.space,block:p.key,revision:n.revision,index:row.index,
                        original:row.raw,title:n.title,organization:org,role:cleaned(role),status:status,date:date,
                        included:certain,warning:certain ? nil:"Check the organization, submission and date.")
                    if !line.valid {line.included=false;line.status="Check"}
                    output.append(line)
                    if output.count>=100 {return output}
                }
            }
        }
        return output
    }
}
