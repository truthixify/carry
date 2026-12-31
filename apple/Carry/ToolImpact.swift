import Foundation

extension ToolBook {
    func validateChanges(_ changes:[ToolChange])throws {
        if kind=="coursework" && changes.contains(where:{
            $0.before?.cells["done"] != "yes" && $0.after?.cells["done"]=="yes" &&
            $0.next?.notes.contains(where:{$0.hasPrefix("Blocked by ")})==true
        }) {throw ToolIssue(message:"Complete the prerequisites before submitting this assignment.")}
    }

    func filtered(_ view:ToolView,report:ToolReport,query:String="",order:String?=nil,descending:Bool=false)->[ToolRow] {
        let book=self
        let key=order ?? view.sort,reverse=order==nil ? view.descending:descending
        let numeric=book.fields.first(where:{$0.id==key})?.number==true
        let cells=Dictionary(report.rows.map{($0.id,$0.cells)},uniquingKeysWith:{a,_ in a})
        func value(_ row:ToolRow)->String {key=="day" ? row.day:cells[row.id]?[key] ?? ""}
        return book.rows.filter{r in
            let values=cells[r.id] ?? [:]
            if let field=view.field,let v=view.value,values[field]?.caseInsensitiveCompare(v) != .orderedSame {return false}
            return query.isEmpty || r.day.contains(query) || values.values.contains{$0.localizedCaseInsensitiveContains(query)}
        }.sorted{l,r in
            let a=value(l),b=value(r)
            if numeric,let x=Decimal(string:a,locale:Locale(identifier:"en_US_POSIX")),
               let y=Decimal(string:b,locale:Locale(identifier:"en_US_POSIX")) {return reverse ? x>y:x<y}
            let order=a.localizedStandardCompare(b)
            return order==(reverse ? ComparisonResult.orderedDescending:.orderedAscending)
        }
    }
}

struct ToolImpact {
    struct ViewChange:Identifiable {
        let id:Int
        let label:String
        let before,after:[String]
        let changed:Int
    }
    let changedRules,indirect:Int
    let views:[ViewChange]
    init(before:ToolBook?,report:ToolReport?,after:ToolBook,output:ToolReport,changes:[ToolChange]){
        changedRules=changes.filter{$0.before != nil && $0.after != nil && $0.before?.rule != $0.after?.rule}.count
        indirect=changes.filter{$0.before==$0.after && $0.prior != $0.next}.count
        let affected=Set(changes.map(\.id))
        var results=[ViewChange]()
        let prior=before?.views ?? []
        for i in 0..<max(prior.count,after.views.count) {
            let left=prior.indices.contains(i) ? prior[i]:nil
            let right=after.views.indices.contains(i) ? after.views[i]:nil
            var a=[String](),b=[String]()
            if let left,let before,let report {a=before.filtered(left,report:report).map(\.id)}
            if let right {b=after.filtered(right,report:output).map(\.id)}
            let changed=Set(a).union(b).intersection(affected).count
            guard left != right || a != b || changed>0 else {continue}
            let label=left?.label==right?.label ? right?.label ?? "" : (left?.label ?? "—")+" → "+(right?.label ?? "—")
            results.append(ViewChange(id:i,label:label,before:a,after:b,changed:changed))
        }
        views=results
    }
    init(_ preview:ToolPreview){
        self.init(before:preview.before?.book,report:preview.before?.report,after:preview.book,output:preview.report,changes:preview.changes)
    }
}

struct ToolTrial {
    let book:ToolBook
    let prior:ToolReport?
    let projected:ToolReport
    let changes:[ToolChange]
    let effects:ToolImpact
    init(_ preview:ToolPreview,in b:Notebook,index:Int,row:String,day:String)throws {
        let call=preview.call
        guard call.owner==b.account?.owner,call.device==b.account?.device,call.currentSources(b),
              b.toolAccess(call.space,sources:call.sources),b.tool(call.tool)==preview.before,
              preview.book.actions.indices.contains(index),preview.book.row(row) != nil,
              Calendar.civil.fromDay(day) != nil else {throw CarryIssue.unconfirmed}
        let key=newID()
        let (new,result)=try ToolRuntime.tryControl(in:preview.book,index:index,row:row,day:day,id:key)
        let diff=new.differences(from:preview.book,was:preview.report,now:result)
        try new.validateChanges(diff)
        // Compare the same control, source row and effective date only.
        if let old=preview.before,old.book.actions.indices.contains(index),old.book.actions[index]==preview.book.actions[index],
           old.book.row(row) != nil,old.book.policies != preview.book.policies {
            let (earlier,baseline)=try ToolRuntime.tryControl(in:old.book,index:index,row:row,day:day,id:key)
            try earlier.validateChanges(earlier.differences(from:old.book,was:old.report,now:baseline))
            prior=baseline
        } else {prior=nil}
        book=new;projected=result;changes=diff
        effects=ToolImpact(before:preview.book,report:preview.report,after:new,output:result,changes:diff)
    }
}
