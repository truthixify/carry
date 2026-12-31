import SwiftUI

struct ReadSections:View {
    let sections:[SectionBlock]
    var body:some View {
        VStack(alignment:.leading,spacing:14) {
            ForEach(sections,id:\.key) { item in
                if item.kind=="text" {
                    Text(AttributedString(item.styledText())).frame(maxWidth:.infinity,alignment:.leading)
                } else if item.kind=="table" {
                    ScrollView(.horizontal) {
                        Grid(alignment:.leading,horizontalSpacing:1,verticalSpacing:1) {
                            ForEach(item.rows.indices,id:\.self) { r in
                                GridRow {
                                    ForEach(item.rows[r].indices,id:\.self) { c in
                                        Text(item.rows[r][c]).padding(8).frame(minWidth:82,alignment:.leading)
                                            .background(r==0 ? Color.pine.opacity(0.1):Color.shelf)
                                    }
                                }
                            }
                        }
                    }
                } else {
                    VStack(alignment:.leading,spacing:5) {
                        if item.kind=="annotation" { AnchorLabel(item:item) }
                        if item.kind=="sticker" { Label("Text on paper",systemImage:"doc.text").font(.caption).foregroundStyle(.secondary) }
                        if !item.supported {
                            Label("Protected \(item.kind)",systemImage:"lock").font(.caption).foregroundStyle(.secondary)
                        }
                        Text(item.plainText).frame(maxWidth:.infinity,alignment:.leading)
                    }
                }
            }
        }.textSelection(.enabled)
    }
}

struct AnchorLabel:View {
    let item:SectionBlock
    var summary:String {
        let author=item["author"]?.string
        let status=item["detached"] == .bool(true) ? " · Choose a new passage" :
            (item["resolved"] == .bool(true) ? " · Resolved" : "")
        let source=item["unverified"] == .bool(true) ? "Local excerpt" : "Revision \(item["revision"]?.integer ?? 1)"
        return item.style.capitalized+" · "+source +
            (author.map{" · "+$0} ?? "")+status
    }
    var body:some View {
        Label(summary,systemImage:item.style=="question" ? "questionmark.bubble":"quote.bubble")
            .font(.caption.weight(.semibold)).foregroundStyle(Color.pine)
    }
}

struct SectionFields:View {
    let item:SectionBlock
    let desk:Desk
    let edit:(SectionBlock,String)->Void
    let attach:()->Void
    private var live:SectionBlock { desk.book.sections.first{$0.key==item.key} ?? item }
    private var text:Binding<String> {
        Binding(get:{item.bodyText},set:{ edit(live.setting("text",.string($0)),"edit") })
    }
    var body:some View {
        switch item.kind {
        case "table":table
        case "list":list
        case "tag":
            HStack {
                Image(systemName:"number").foregroundStyle(Color.pine)
                TextField("Tag",text:text).accessibilityLabel("Tag name")
            }
        case "annotation":annotation
        case "link":link
        case "sticker":label
        case "attachment":
            if let reference=item.sourceReference,let space=desk.space {
                NavigationLink {
                    SourceReader(desk:desk,space:space,file:reference.file,initial:reference.revision,digest:reference.digest)
                } label:{
                    Label("\(reference.name) · Revision \(reference.revision)",systemImage:"paperclip")
                }.accessibilityIdentifier("Read attachment "+reference.name)
            } else {ReadSections(sections:[item])}
        default:ReadSections(sections:[item])
        }
    }
    private var annotation:some View {
        VStack(alignment:.leading,spacing:9) {
            AnchorLabel(item:item)
            Text("“\(item["excerpt"]?.string ?? "")”").foregroundStyle(.secondary).italic()
            TextField("Feedback",text:text,axis:.vertical).accessibilityLabel(item.style.capitalized+" text")
            if let saved=item["evidence"]?.object,let file=saved["file"]?.string,let revision=saved["revision"]?.string {
                if let claim=desk.account?.library?.claims?.first(where:{$0.note==desk.book.selected && $0.id==item.key}) {
                    Text((claim.fileName ?? "Cited source")+" · Revision "+revision).font(.caption)
                    if let before=claim.before {Text(before.where+" · "+before.label).font(.caption)}
                    if let decision=claim.decision {Button("Review evidence change") {desk.inbox(decision)}}
                    else {Text(claim.reason).font(.caption)}
                }
                if let space=desk.space,desk.account?.library?.files?.contains(where:{$0.file==file})==true {
                    NavigationLink("Open cited revision "+revision) {
                        SourceReader(desk:desk,space:space,file:file,initial:revision,digest:"")
                    }
                }
            }
            HStack {
                if item["evidence"]==nil {Button(item["resolved"] == .bool(true) ? "Reopen":"Resolve") {
                    edit(live.setting("resolved",.bool(item["resolved"] != .bool(true))),"annotate")
                }}
                if item["detached"] == .bool(true) { Button("Reattach",action:attach) }
            }.font(.subheadline.weight(.medium))
        }.padding(14).background(Color.pine.opacity(0.06),in:RoundedRectangle(cornerRadius:12))
    }
    @ViewBuilder private var link:some View {
        VStack(alignment:.leading,spacing:8) {
            TextField("Link label",text:text)
            if let target=item["target"]?.string {
                if let linked=desk.book.note(target),linked.space==desk.book.current?.space {
                    Button(linked.title.noteTitle,systemImage:"arrow.up.right.square") {desk.select(target)}.disabled(!desk.stored)
                } else { Label("Related note unavailable",systemImage:"link").foregroundStyle(.secondary) }
            } else {
                TextField("Link address",text:Binding(get:{item["url"]?.string ?? ""},set:{edit(live.setting("url",.string($0)),"edit")}))
                    .textInputAutocapitalization(.never).autocorrectionDisabled().keyboardType(.URL).font(.callout)
                if let raw=item["url"]?.string,let url=URL(string:raw),url.isWebLink {
                    Link(destination:url) {Label("Open \(url.host ?? "link")",systemImage:"arrow.up.right.square")}
                } else {Text("Use a complete http or https address.").font(.caption).foregroundStyle(.secondary)}
            }
        }
    }
    private var label:some View {
        VStack(alignment:.leading,spacing:6) {
            if let page=desk.book.visiblePages.first(where:{$0.id==item["page"]?.string}) {
                Button(page.title,systemImage:"pencil.tip") {desk.setDocument(false);desk.showPage(page)}.disabled(!desk.stored)
            } else {Label("Removed page",systemImage:"trash").foregroundStyle(.secondary)}
            TextField("Text on paper",text:text,axis:.vertical)
                .accessibilityIdentifier("paper.words")
            if item.needsPaperFit {
                Label("Some words are outside this box.",systemImage:"exclamationmark.triangle")
                    .font(.callout).foregroundStyle(.secondary).accessibilityIdentifier("paper.overflow")
                if item.fittingPaperText() != nil {
                    Button("Fit box to text",systemImage:"arrow.up.left.and.arrow.down.right"){
                        if let adjusted=live.fittingPaperText(){edit(adjusted,"resize")}
                    }.accessibilityIdentifier("paper.fit")
                } else {Text("Split the text into smaller boxes or put it in the typed note.").font(.callout)}
            }
            step("width",max:768-(item["x"]?.integer ?? 0))
            step("height",max:1024-(item["y"]?.integer ?? 0))
        }.padding(14).background(Color.shelf,in:RoundedRectangle(cornerRadius:10))
    }
    private func step(_ key:String,max limit:Int) -> some View {
        let value=item[key]?.integer ?? 1
        let name=desk.book.region.label(key=="width" ? "Width":"Height")
        let number=value.formatted(.number.locale(desk.book.region.locale))
        return Stepper(name+" "+number,value:Binding(get:{value},set:{edit(live.setting(key,.int($0)),"resize")}),
                       in:1...Swift.max(1,limit),step:8)
            .font(.callout).accessibilityIdentifier("paper."+key)
    }
    private func changeList(_ update:(inout [String])->Void,command:String="edit") {
        var values=live.items
        update(&values)
        edit(live.setting("items",.strings(values)),command)
    }
    private var list:some View {
        VStack(alignment:.leading,spacing:3) {
            ForEach(item.items.indices,id:\.self) { i in
                HStack(alignment:.firstTextBaseline) {
                    Text(item["ordered"] == .bool(true) ? "\(i+1).":"•").foregroundStyle(Color.pine)
                    TextField("List item",text:Binding(get:{item.items[i]},set:{value in
                        changeList { if $0.indices.contains(i) {$0[i]=value} }
                    }),axis:.vertical).accessibilityLabel("List item \(i+1)").frame(minHeight:42)
                    if item.items.count>1 {
                        Button { changeList({if $0.indices.contains(i) {$0.remove(at:i)}},command:"delete") } label:{
                            Image(systemName:"minus.circle")
                        }.accessibilityLabel("Remove item \(i+1)").frame(width:40,height:40)
                    }
                }
            }
            HStack {
                Button("Add item",systemImage:"plus") { changeList({$0.append("")},command:"insert") }.disabled(item.items.count>=300)
                Button(item["ordered"] == .bool(true) ? "Use bullets":"Number items") {
                    edit(live.setting("ordered",.bool(item["ordered"] != .bool(true))),"format")
                }
            }.font(.subheadline.weight(.medium))
        }
    }
    private func changeTable(_ command:String,_ update:(inout [[String]])->Void) {
        var rows=live.rows
        update(&rows)
        edit(live.setting("rows",.list(rows.map(Value.strings))),command)
    }
    private var table:some View {
        let rows=item.rows
        return VStack(alignment:.leading,spacing:8) {
            ScrollView(.horizontal) {
                Grid(horizontalSpacing:1,verticalSpacing:1) {
                    ForEach(rows.indices,id:\.self) { r in
                        GridRow {
                            ForEach(rows[r].indices,id:\.self) { c in
                                TextField("Cell",text:Binding(get:{rows[r][c]},set:{value in
                                    changeTable("edit") { updated in
                                        if updated.indices.contains(r),updated[r].indices.contains(c) {updated[r][c]=value}
                                    }
                                }),axis:.vertical)
                                .accessibilityLabel("Row \(r+1), column \(c+1)")
                                .padding(10).frame(width:134,alignment:.leading)
                                .background(r==0 ? Color.pine.opacity(0.10):Color.shelf)
                            }
                        }
                    }
                }
            }
            HStack {
                Button("Row",systemImage:"plus") {
                    changeTable("insert") { $0.append(Array(repeating:"",count:$0.first?.count ?? 1)) }
                }.disabled(rows.count>=200)
                Button("Column",systemImage:"plus") {
                    changeTable("insert") { updated in for i in updated.indices {updated[i].append("")} }
                }.disabled((rows.first?.count ?? 0)>=16)
                Menu("Trim",systemImage:"minus") {
                    Button("Remove last row",role:.destructive) {
                        changeTable("delete") { if $0.count>1 {$0.removeLast()} }
                    }.disabled(rows.count<=1)
                    Button("Remove last column",role:.destructive) {
                        changeTable("delete") { updated in for i in updated.indices where updated[i].count>1 {updated[i].removeLast()} }
                    }.disabled((rows.first?.count ?? 0)<=1)
                }
            }.font(.subheadline.weight(.medium))
        }
    }
}

extension URL {
    var isWebLink:Bool {
        ["http","https"].contains(scheme?.lowercased() ?? "") && !(host ?? "").isEmpty && user==nil && password==nil
    }
}
