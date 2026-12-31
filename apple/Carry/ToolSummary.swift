import SwiftUI

// Readable copies are deliberately separate from the editable archive.
// A new note begins as a private draft. Carry's regular sharing review
// applies only if its owner later saves it and chooses to share it.
struct ToolSummary {
    let title,text:String
    init(tool:SavedTool,customer:String?=nil,unit:String?=nil,region:AccountPreferences?=nil)throws {
        func number(_ raw:String,_ unit:String="")->String {
            if let region {return RegionalNumber.display(raw,unit:unit,locale:region.locale)}
            return unit.isEmpty ? raw:raw+" "+unit
        }
        func day(_ raw:String)->String {region?.dayLabel(raw) ?? raw}
        func label(_ key:String)->String {region?.label(key) ?? key}
        let book=tool.book
        let heading=book.title+" · v\(tool.version) · "+label("rule")+" \(tool.rule)"
        var lines=[String]()
        if book.kind=="invoices" {
            guard let customer,let unit else {throw ToolIssue(message:"Choose one client and currency.")}
            let selected=book.rows.filter{$0.cells["name"]==customer && $0.cells["currency"]==unit && $0.cells["approved"]=="yes"}
            guard !selected.isEmpty else {throw ToolIssue(message:"Approve a deliverable before drafting this invoice.")}
            title=String((label("Invoice draft")+" · "+customer).prefix(120))
            lines=[label("DRAFT · Not sent"),customer,heading,""]
            var total=Decimal.zero
            for row in selected {
                let raw=tool.report.row(row.id)?.cells["amount"] ?? ""
                guard let amount=Decimal(string:raw,locale:Locale(identifier:"en_US_POSIX")) else {throw CarryIssue.unconfirmed}
                total+=amount
                lines.append(day(row.day)+" · "+(row.cells["work"] ?? ""))
                let rate=row.cells["rate"] ?? "",units=row.cells["units"] ?? ""
                lines.append(number(units)+" × "+number(rate)+" · "+number(raw,unit))
            }
            lines.append("")
            lines.append(label("Draft total")+" · "+number(NSDecimalNumber(decimal:total).stringValue,unit))
        } else {
            title=String((book.title+" · "+label("snapshot")).prefix(120))
            lines=[heading]
            for item in tool.report.totals {lines.append(item.name+" · "+number(item.value,item.unit))}
            for row in book.rows {
                guard let output=tool.report.row(row.id) else {throw CarryIssue.unconfirmed}
                lines.append("");lines.append(day(row.day)+" · "+row.label)
                for f in book.fields where f.id != "name" {
                    let value=book.display(output.cells[f.id] ?? "",field:f,row:row,locale:region?.locale)
                    lines.append(f.label+" · "+value)
                }
                lines+=output.notes
            }
        }
        text=lines.joined(separator:"\n")
        if text.utf16.count>100_000 || title.utf16.count>200 {
            throw ToolIssue(message:"This copy is too long for a single note. Export the editable file instead.")
        }
    }
}
struct ToolSummaryPage:View {
    @Bindable var desk:Desk
    let tool:SavedTool
    @State private var client:String?
    @State private var unit:String?
    @State private var confirm=false
    private var invoices:Bool {tool.book.kind=="invoices"}
    private var approved:[ToolRow] {tool.book.rows.filter{$0.cells["approved"]=="yes"}}
    private var names:[String] {Set(approved.compactMap{$0.cells["name"]}).sorted()}
    private var currencies:[String] {Set(approved.filter{$0.cells["name"]==client}.compactMap{$0.cells["currency"]}).sorted()}
    private var allowed:Bool {
        !desk.locked && tool.state=="active" && desk.book.tool(tool.id)==tool && tool.current(desk.book) &&
            !desk.book.toolQueue.contains(where:{$0.call.tool==tool.id})
    }
    var body:some View {
        Form {
            if allowed {
                if invoices {
                    Section {
                        Picker("Client",selection:$client){
                            Text("Choose").tag(nil as String?)
                            ForEach(names,id:\.self){Text($0).tag(Optional($0))}
                        }.onChange(of:client){_,_ in unit=currencies.count==1 ? currencies.first:nil}
                        Picker("Currency",selection:$unit){
                            Text("Choose").tag(nil as String?)
                            ForEach(currencies,id:\.self){Text($0).tag(Optional($0))}
                        }
                    } footer:{Text("Only approved units for one client in one currency appear here. Nothing is sent, charged or scheduled.")}
                }
                if let summary=try? ToolSummary(tool:tool,customer:client,unit:unit,region:desk.book.region) {
                    Section("Read the full copy"){
                        Text(summary.text).textSelection(.enabled)
                    }
                    Section {
                        Button("Create a draft note",systemImage:"doc.badge.plus"){confirm=true}
                            .confirmationDialog("Make a new private draft in this project?",isPresented:$confirm,titleVisibility:.visible) {
                                Button("Make draft"){save(summary)}
                            } message:{Text("The copy won’t update with the register. Review the note separately before saving or sharing it.")}
                    } footer:{Text("The draft stays on this device until you save it. You can later choose who may read the saved note using Sharing.")}
                } else {
                    Text(invoices ? "Choose an approved client and currency to see the draft.":"This summary is too long for one note. Export the editable file instead.")
                }
            } else {Text("Review pending changes or reopen the latest tool before making a copy.")}
        }.navigationTitle(invoices ? "Invoice draft":"Review snapshot").navigationBarTitleDisplayMode(.inline)
        .onAppear {if names.count==1 {client=names.first}}
    }
    private func save(_ summary:ToolSummary){
        guard allowed,let space=desk.account?.spaces.first(where:{$0.id==tool.space}) else {return}
        if desk.changeBook({b in
            b.rememberLocation()
            b.add(space:space,title:summary.title,text:summary.text)
        }) {
            desk.editingDocument=false
            desk.showLibrary=false
            desk.panel=nil
        }
    }
}
