import SwiftUI
import UniformTypeIdentifiers

struct PaperPanel:View {
    @Bindable var desk:Desk
    private var account:Account? {desk.account}
    private var project:Space? {account?.spaces.first{$0.id==desk.paperSpace}}
    var body:some View {
        Form {
            if !desk.message.isEmpty || !desk.stored {Notice(desk:desk)}
            if let account,!desk.locked {
                if account.spaces.isEmpty {Text("Create a project before printing or adding a scan.")}
                else {
                    Picker("Project",selection:$desk.paperSpace){
                        if project==nil {Text("Choose a project").tag(nil as String?)}
                        ForEach(account.spaces){p in Text(p.display(in:account.spaces)).tag(Optional(p.id))}
                    }
                }
                if let project {
                    if desk.book.paperAvailable(project.id) {content(project)}
                    else {Text("Reconnect to confirm your access to these pages.")}
                }
                Button("Check for changes",systemImage:"arrow.clockwise"){Task {await desk.refresh()}}.disabled(desk.busy)
            }
        }
    }
    @ViewBuilder private func content(_ project:Space)->some View {
        let space=project.id
        let pages=desk.book.paperShelf.pages.filter{$0.space==space}
        let scans=desk.book.paperShelf.scans.filter{$0.space==space}
        let waiting=desk.book.paperQueue.filter{$0.call.space==space}
        Section {
            NavigationLink {
                PaperPlan(desk:desk,space:space)
            } label:{Label("Prepare a study sheet",systemImage:"printer")}
            NavigationLink {
                PaperCapture(desk:desk,space:space,notebook:false)
            } label:{Label("Scan a printed sheet",systemImage:"viewfinder")}
            NavigationLink {
                PaperCapture(desk:desk,space:space,notebook:true)
            } label:{Label("Bring in a notebook page",systemImage:"book.pages")}
        } footer:{Text("A printed page remembers the task list at the time it was issued. New work stays on your calendar.")}
        if !waiting.isEmpty {
            Section("On this device") {
                ForEach(waiting){post in
                    PendingPaper(desk:desk,post:post)
                }
            }
        }
        let held=(desk.book.paperHeld ?? []).filter{$0.space==space}
        if !held.isEmpty {
            Section("Set aside on this device"){
                ForEach(held){photo in
                    NavigationLink {
                        PaperCapture(desk:desk,space:space,notebook:false,held:photo)
                    } label:{Label(photo.item.capturedAt.asDate.formatted(),systemImage:"photo")}
                }
            }
        }
        if !pages.isEmpty {
            Section("Study sheets"){
                ForEach(pages.filter{$0.number==1}){page in
                    NavigationLink {
                        PaperPreview(desk:desk,space:space,batch:page.batch)
                    } label:{
                        VStack(alignment:.leading,spacing:4){
                            Text(page.day+" · Edition \(page.edition)")
                            Text("\(page.total) "+(page.total==1 ? "page":"pages")+" · "+page.code).font(.footnote).foregroundStyle(.secondary)
                        }
                    }
                }
            }
        }
        if !scans.isEmpty {
            Section("Compared pages") {
                ForEach(scans){s in
                    NavigationLink {
                        ScanReview(desk:desk,space:space,id:s.id)
                    } label:{
                        VStack(alignment:.leading,spacing:4) {
                            Text(pages.first{$0.id==s.page}?.title ?? "Notebook page")
                            Text(s.at.asDate.formatted()).font(.caption)
                            if s.page != nil {Text("\(s.completed) completed · \(s.unsure) to review").font(.callout)}
                            if !s.suggestions.isEmpty {Text("\(s.suggestions.count) suggested additions").font(.footnote)}
                        }
                    }
                }
            }
        }
    }
}
private struct PendingPaper:View {
    @Bindable var desk:Desk
    let post:PaperPost
    @State private var dismissChange=false
    private var label:String {
        if post.needsPhoto {return "Photo and comparison"}
        switch post.call.command.kind {
        case "issue":return "New study sheet"
        case "add":return "Handwritten task"
        case "undo":return "Undo completion"
        default:return "Paper comparison"
        }
    }
    var body:some View {
        VStack(alignment:.leading,spacing:7) {
            Text(label).font(.headline)
            Text(post.problem ?? (post.original != nil && post.uploaded ? "Photo received. Comparison pending.":"Waiting to sync. Tasks stay unchanged until accepted."))
            if let original=post.original {
                NavigationLink("Review saved photo"){PendingPaperImage(desk:desk,item:post,photo:original)}
            }
            HStack {
                Button("Retry"){retry()}.buttonStyle(.borderless).disabled(desk.busy)
                if post.problem != nil {
                    Button("Set aside",role:.destructive){dismissChange=true}.buttonStyle(.borderless).disabled(desk.busy)
                }
            }
        }
        .confirmationDialog("Stop retrying this change?",isPresented:$dismissChange,titleVisibility:.visible){
            Button("Set aside",role:.destructive){
                _=desk.changeBook{b in
                    guard b.paperQueue.contains(post),post.problem != nil else {throw CarryIssue.unconfirmed}
                    if let image=post.original {
                        b.paperHeld=(b.paperHeld ?? [])+[PaperHeld(space:post.call.space,item:image)]
                    }
                    b.paperQueue.removeAll{$0.id==post.id}
                    b.rememberDependencies()
                }
            }
        }message:{Text("This won’t reverse an accepted change. The original photo stays on this device.")}
    }
    private func retry(){
        guard desk.changeBook({b in
            guard let i=b.paperQueue.firstIndex(of:post),let device=b.account?.device else {throw CarryIssue.unconfirmed}
            b.paperQueue[i].problem=nil;b.paperQueue[i].device=device
            for id in [post.id,post.original?.id].compactMap({$0}) {
                b.ledger.entries[id]?.held=false;b.ledger.entries[id]?.retry=nil
            }
        }) else {return}
        Task {await desk.refresh()}
    }
}
struct PaperHeld:Codable,Identifiable,Equatable {
    let space:String
    let item:DeviceInbox.Item
    var id:String {item.id}
}
private struct PendingPaperImage:View {
    @Bindable var desk:Desk
    let item:PaperPost
    let photo:DeviceInbox.Item
    var body:some View {
        if !desk.locked,desk.book.paperAvailable(item.call.space),desk.book.paperQueue.contains(item),
           let bytes=try? desk.paperPhotos.read(photo),let image=UIImage(data:bytes) {
            Image(uiImage:image).resizable().scaledToFit().accessibilityLabel("Original photo waiting for comparison")
        } else {Text("Return to Paper Twin to see the latest comparison.")}
    }
}
struct PaperPlan:View {
    @Bindable var desk:Desk
    let space:String
    var after:String?=nil
    @State private var plan:PaperFollowUp?
    @State private var day=Date()
    @State private var excluded=Set<String>()
    @State private var batch:String?

    private func load() {
        guard !desk.locked,batch==nil else {return}
        plan=PaperFollowUp(desk.book,space:space,after:after)
        if let plan {day=plan.day}
        excluded=[]
    }

    var body:some View {
        Form {
            if !desk.message.isEmpty || !desk.stored {Notice(desk:desk)}
            if !desk.locked,desk.book.paperAvailable(space) {
                if let batch,let plan,plan.owner==desk.book.owner {
                    if desk.book.paperShelf.edition(batch,space:space) != nil {
                        NavigationLink("Preview and print"){PaperPreview(desk:desk,space:space,batch:batch)}
                    } else {
                        Text("Waiting for the registered copy. Check Paper Twin after syncing.")
                        Button("Check Sync"){desk.panel = .sync}
                    }
                } else if let plan,plan.current(desk.book) {
                    tasks(plan)
                } else {
                    Text("The task list or comparison changed. Review it again before printing.")
                    Button("Reload open tasks"){load()}
                }
            }
        }
        .navigationTitle("Study sheet").navigationBarTitleDisplayMode(.inline)
        .onAppear{if plan==nil {load()}}
    }
    @ViewBuilder private func tasks(_ plan:PaperFollowUp)->some View {
        let count=plan.lines.filter{!excluded.contains($0.id)}.count
        Section {
            if let previous=plan.previous {
                LabeledContent("Previous sheet",value:desk.book.region.dayLabel(previous))
            }
            DatePicker("Study day",selection:$day,displayedComponents:.date).environment(\.timeZone,plan.zone)
            Text("\(count) open tasks · \((count+7)/8) pages").font(.footnote)
            if !desk.book.canPrintTasks(space) {
                Text("Sync calendar changes and pending scans before printing.")
                Button("Check Sync"){desk.panel = .sync}
            }
            if count>1000 {Text("Select up to 1,000 tasks for one study sheet.")}
            Button("Prepare sheet",systemImage:"doc.badge.plus"){
                guard let command=try? plan.issue(in:desk.book,day:day,excluding:excluded) else {
                    desk.message=String(localized:"The task list or comparison changed. Review it again before printing.")
                    return
                }
                batch=desk.submitPaper(space,command)
            }.disabled(!(1...1000).contains(count) || desk.busy || !desk.stored || !desk.book.canPrintTasks(space))
        } footer:{Text("Eight tasks per page. The date labels the plan and leaves deadlines unchanged. Each issue gets a new edition when it syncs.")}
        Section("Open tasks"){
            if plan.lines.isEmpty {
                Text("There are no open tasks in this project.")
                Button("Open Calendar"){desk.panel = .calendar}
            }
            ForEach(plan.lines){line in
                Toggle(isOn:Binding(get:{!excluded.contains(line.id)},set:{included in
                    if included {excluded.remove(line.id)} else {excluded.insert(line.id)}
                })){
                    VStack(alignment:.leading,spacing:3) {
                        Text(line.task.title)
                        origin(line.origin).font(.footnote).foregroundStyle(.secondary)
                        if let due=line.task.due {Text(desk.book.region.label("Due")+" "+desk.book.region.dayLabel(due)).font(.footnote)}
                    }
                }
            }
        }
    }
    @ViewBuilder private func origin(_ value:PaperFollowUp.Origin)->some View {
        switch value {
        case .open:Text("Still open from the previous sheet")
        case .changed:Text("Updated since printing")
        case .additional:Text("Other open work")
        case .handwritten:Text("Confirmed from this photo")
        case .project:EmptyView()
        }
    }
}

private struct PaperPreview:View {
    @Bindable var desk:Desk
    let space,batch:String
    @State private var pdf:Data?
    @State private var export=false
    @State private var list=false
    @State private var error=""
    private var pages:[PrintPage] {desk.book.paperShelf.edition(batch,space:space) ?? []}
    private var label:String {pages.first?.day ?? "Study plan"}
    private var table:some View {
        List {
            ForEach(pages){page in
                Section(page.title+" · "+page.code){
                    ForEach(page.rows){row in
                        VStack(alignment:.leading){
                            Text(row.title)
                            Text("Open at print · v\(row.revision)")
                            if let due=row.due {Text(desk.book.region.label("Due")+" "+desk.book.region.dayLabel(due))}
                        }
                    }
                }
            }
        }
    }
    private func buttons(_ data:Data,title:String)->some View {
        HStack(spacing:18) {
            AirPrintControl(pdf:data,title:title)
            Button("Save PDF",systemImage:"square.and.arrow.down"){export=true}
        }.padding(.vertical,8)
        .fileExporter(isPresented:$export,document:SavedOriginal(data:data),contentType:.pdf,defaultFilename:"Study plan "+label) { result in
            if case .failure=result {error="Couldn’t save this PDF. Your registered page is still here."}
        }
    }
    var body:some View {
        VStack {
            if !desk.locked,desk.book.paperAvailable(space),let first=pages.first {
                Picker("Read as",selection:$list){
                    Text("Page").tag(false)
                    Text("Task list").tag(true)
                }.pickerStyle(.segmented).padding(.horizontal)
                if list {table
                } else if let pdf {ReadingPDF(bytes:pdf).id(batch)}
                else if error.isEmpty {ProgressView("Preparing the PDF…")}
                if !error.isEmpty {Text(error).font(.footnote)}
                if let pdf {buttons(pdf,title:first.title)}
            } else if !desk.locked {
                Text("The full sheet is unavailable. Check Sync before printing.")
            }
        }.navigationTitle(label).navigationBarTitleDisplayMode(.inline)
        .task(id:[batch,desk.book.region.locale.identifier,desk.book.region.dateFormat]) {
            pdf=nil;error=""
            guard !desk.locked,desk.book.paperAvailable(space),let name=desk.account?.spaces.first(where:{$0.id==space})?.title else {return}
            do {pdf=try PaperDocument.pdf(pages,project:name,region:desk.book.region)}
            catch {self.error="Couldn’t fit the full plan on the printed sheet. Check the task list and shorten long titles before creating a new edition."}
        }
    }
}
private struct AirPrintControl:UIViewRepresentable {
    let pdf:Data
    let title:String
    func makeUIView(context:Context)->UIButton {
        let b=UIButton(type:.system)
        b.setTitle(" Print",for:.normal)
        b.setImage(UIImage(systemName:"printer"),for:.normal)
        b.isEnabled=UIPrintInteractionController.isPrintingAvailable
        b.addAction(UIAction { [weak b] _ in
            guard let b,let window=b.window,window.isKeyWindow else {return}
            let printer=UIPrintInteractionController.shared
            let info=UIPrintInfo(dictionary:nil)
            info.jobName=title;info.outputType = .general
            printer.printInfo=info;printer.printingItem=pdf
            printer.present(from:b.bounds,in:b,animated:true)
        },for:.touchUpInside)
        return b
    }
    func updateUIView(_ uiView:UIButton,context:Context) {}
    func sizeThatFits(_ proposal:ProposedViewSize,uiView:UIButton,context:Context)->CGSize? {uiView.intrinsicContentSize}
}
