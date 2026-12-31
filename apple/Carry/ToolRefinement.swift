import Foundation

struct ToolRefinement {
    let edited:ToolBook
    let rule:ToolPolicy?
    let explanation:String
    init(_ input:String,in book:ToolBook,now:Date=Date())throws {
        let raw=input.trimmingCharacters(in:.whitespacesAndNewlines)
        let words=Set(AskIntent.words(raw))
        guard !raw.isEmpty,raw.utf16.count<=240,
              words.isDisjoint(with:["publish","send","email","pay","connect","unless","not","never","except","without","delete","cancel"]) else {
            throw ToolIssue(message:"Change one field, view or calculation at a time. Connections and sends need separate approval.")
        }
        var next=book
        func field(_ key:String)->Int? {
            let name=key.trimmingCharacters(in:.whitespacesAndNewlines).lowercased()
            return next.fields.firstIndex{$0.label.lowercased()==name || $0.id==name}
        }
        if book.kind=="tutoring",
           let match=raw.firstMatch(of:#/(?i)^(?:from\s+(today|\d{4}-\d\d-\d\d)[, ]+\s*)?paired lessons?\s+(?:use|cost|take|uses|costs)\s+(half(?:\s+a)?|one|\d+(?:\.\d{1,4})?)\s+credits?[.!]?$/#){
            let effective=match.1.map(String.init)?.lowercased() ?? "today"
            let date=effective=="today" ? book.day(now):effective
            let amount=String(match.2).lowercased()
            let value=amount.hasPrefix("half") ? "0.5":amount=="one" ? "1":amount
            guard Calendar.civil.fromDay(date).map({Calendar.civil.dayKey($0)==date})==true,
                  var formulas=book.policies.first(where:{$0.version==book.policy(on:date)})?.formulas else {
                throw ToolIssue(message:"Check the day the paired lesson rule should begin.")
            }
            formulas["credits"] = #"unit(if(eq(event,"Single"),times(-1,quantity),if(eq(event,"Paired"),times(-"# +
                value + #",quantity),quantity)),"credits")"#
            rule=ToolPolicy(version:book.rule+1,from:date,formulas:formulas)
            explanation="Paired attendance uses "+value+" credits per lesson beginning "+date+". Single lessons still use one."
        } else if let match=raw.firstMatch(of:#/(?i)^(?:rename|change)\s+(.+?)\s+to\s+(.+?)\.?$/#) {
            let target=String(match.1),label=String(match.2)
            guard !label.isEmpty,label.utf16.count<=80 else {throw ToolIssue(message:"Choose a shorter name.")}
            if ["register","tool","title"].contains(target.lowercased()) {next.title=label}
            else if let i=field(target){next.fields[i].label=label}
            else if let i=next.actions.firstIndex(where:{$0.label.caseInsensitiveCompare(target) == .orderedSame}) {next.actions[i].label=label}
            else if let i=next.views.firstIndex(where:{$0.label.caseInsensitiveCompare(target) == .orderedSame}) {next.views[i].label=label}
            else {throw ToolIssue(message:"Name an existing field, button, view or title.")}
            rule=nil;explanation="Rename "+target+" to "+label+"."
        } else if let match=raw.firstMatch(of:#/(?i)^(?:show only|filter by)\s+(.+?)\s+(?:is|=)\s+(.+?)\.?$/#),
                  let i=field(String(match.1)) {
            let f=book.fields[i],value=String(match.2)
            let label=f.label+" · "+value
            next.views.insert(ToolView(label:label,style:"list",sort:"day",field:f.id,value:value),at:0)
            rule=nil;explanation="Add a filtered view for "+label+"."
        } else if let match=raw.firstMatch(of:#/(?i)^add (?:a )?(text|decimal|date|integer|flag) field (?:called )?(.+?)\.?$/#) {
            let label=String(match.2),type=String(match.1).lowercased()
            guard let key=(1...24).map({"field_"+String($0)}).first(where:{key in !book.fields.contains{$0.id==key}}) else {
                throw ToolIssue(message:"This tool already has the maximum of 24 fields.")
            }
            next.fields.append(ToolField(id:key,label:label,type:type))
            rule=nil;explanation="Add an optional "+type+" field named "+label+"."
        } else {throw ToolIssue(message:"Try “Rename Student to Learner” or “Add a text field called Group”. Edit other calculations directly.")}
        edited=next
    }
}

struct ToolRestore {
    static func rebase(_ item:ToolPost,onto current:SavedTool,notebook:Notebook)throws->ToolPreview {
        guard item.call.tool==current.id,item.problem != nil,item.call.kind=="add",
              let before=item.base,current.state=="active",current.current(notebook) else {throw CarryIssue.unconfirmed}
        let inserted=item.call.book.rows.filter{before.row($0.id)==nil}
        guard inserted.count==1,let row=inserted.first,current.book.row(row.id)==nil,
              !current.history.contains(where:{$0.operation==item.id || $0.rows.contains(where:{$0.id==row.id})}) else {
            throw ToolIssue(message:"This entry may already exist. Check the accepted history.")
        }
        let next=try current.book.updating(row,adding:true)
        return try notebook.planTool("add",reason:"Reviewed a waiting entry with the current rule.",current:current,book:next)
    }
}
