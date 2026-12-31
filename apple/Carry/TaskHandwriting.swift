import SwiftUI

struct HandwritingVisit:Identifiable {
    let id=newID()
    let owner,note:String
    private enum Source {
        case linked(LectureValue.Region)
        case recognized(InkRegion)
    }
    private let source:Source
    init(owner:String,note:String,region:LectureValue.Region) {
        self.owner=owner
        self.note=note
        source = .linked(region)
    }
    init(owner:String,note:String,reading:InkRegion) {
        self.owner=owner
        self.note=note
        source = .recognized(reading)
    }
    func area(owner:String,note:String,page:InkPage)->CGRect? {
        guard self.owner==owner,self.note==note else {return nil}
        if case let .recognized(line)=source {return line.matches(page) ? line.box:nil}
        guard case let .linked(region)=source,region.current(page) else {return nil}
        let size=InkPage.size
        return CGRect(x:CGFloat(region.x)*size.width/1000,y:CGFloat(region.y)*size.height/1000,
                      width:CGFloat(region.width)*size.width/1000,height:CGFloat(region.height)*size.height/1000)
    }
}

extension LectureValue.Region {
    var fields:SectionBlock {
        ["page":.string(page),"stamp":.string(stamp),"x":.int(x),"y":.int(y),
         "width":.int(width),"height":.int(height)]
    }
    var position:PaperPosition {
        let size=InkPage.size
        let center=CGPoint(x:(CGFloat(x)+CGFloat(width)/2)*size.width/1000,
                           y:(CGFloat(y)+CGFloat(height)/2)*size.height/1000)
        let scale=min(4,max(1,900/max(1,CGFloat(max(width,height)))))
        return PaperPosition(fullPage:width==1000 && height==1000,relativeZoom:scale,center:center)
    }
}

extension ProjectTask {
    func change(from original:ProjectTask)->SectionBlock {
        var change:SectionBlock=["kind":.string("task"),"task":.object(fields)]
        if original.ink != nil && ink==nil {change["removeInk"] = .bool(true)}
        return change
    }
}

extension Notebook {
    // Only saved sheet versions are eligible. A newer local drawing hides
    // its saved counterpart until the author resolves or saves that edit.
    func linkableSheets(note id:String,space:String)->[InkPage] {
        guard let saved=note(id),saved.space==space,
              let account,account.spaces.contains(where:{$0.id==space}),
              account.library?.closed.contains(where:{$0.note==id || ($0.note==nil && $0.space==space)}) != true else {return []}
        let local=draft(id)?.write
        if let local,local.space != space || local.owner != owner {return []}
        let pending=local?.pages ?? []
        return (saved.pages ?? []).filter { page in
            !page.removed && !pending.contains(where:{$0.id==page.id && ($0.removed || $0.stamp != page.stamp)})
        }.sorted {$0.rank == $1.rank ? $0.id<$1.id:$0.rank<$1.rank}
    }

    mutating func revealHandwriting(_ region:LectureValue.Region,note:String,space:String)->Bool {
        guard let saved=linkableSheets(note:note,space:space).first(where:region.current) else {return false}
        var next=self
        next.rememberLocation()
        next.selected=note
        guard next.canEdit,!next.needsRecovery,next.visiblePages.contains(where:region.current) else {return false}
        next.openDocument=nil
        next.focusPage(saved)
        next.rememberPaper(region.position,note:note,page:saved.id)
        next.setWriting(true)
        self=next
        return true
    }
}

extension Desk {
    func openHandwriting(_ region:LectureValue.Region,note:String,space:String) {
        guard !locked,stored,session?.owner==account?.owner,session?.expired==false else {return}
        guard book.linkableSheets(note:note,space:space).contains(where:region.current) else {
            message="The handwriting changed or was removed. Review the original note."
            return
        }
        guard changeBook({ book in
            guard book.revealHandwriting(region,note:note,space:space) else {throw CarryIssue.ink}
        }) else {return}
        showLibrary=false
        panel=nil
        paperVisit=HandwritingVisit(owner:book.owner,note:note,region:region)
    }
}

struct TaskHandwriting:View {
    let desk:Desk
    let space:String
    let note:String
    @Binding var ink:LectureValue.Region?
    private var pages:[InkPage] { desk.book.linkableSheets(note:note,space:space) }
    var body:some View {
        if !pages.isEmpty || ink != nil {
            Section {
                Picker("Handwritten page",selection:Binding(get:{ink?.page ?? ""},set:{key in
                    ink=pages.first{$0.id==key}.map{.init(page:$0.id,stamp:$0.stamp,x:0,y:0,width:1000,height:1000)}
                })) {
                    Text("None").tag("")
                    if let ink,!pages.contains(where:{$0.id==ink.page}) {
                        Text("Unavailable page").tag(ink.page)
                    }
                    ForEach(Array(pages.enumerated()),id:\.element.id) { i,sheet in
                        if sheet.label.isEmpty {Text("Page \(i+1)").tag(sheet.id)}
                        else {Text(sheet.label).tag(sheet.id)}
                    }
                }
                if let selected=ink {
                    if let page=pages.first(where:selected.current) {
                        ViewThatFits(in:.horizontal) {
                            HStack {parts(page,selected)}.fixedSize(horizontal:true,vertical:false)
                            VStack(alignment:.leading) {parts(page,selected)}
                        }.buttonStyle(.bordered)
                        LectureInk(sheet:page,region:selected) {ink=$0}
                    } else {
                        Text("The handwriting changed or was removed. Review the original note.")
                        if let replacement=pages.first(where:{$0.id==selected.page}) {
                            Button("Review current page") {
                                ink = .init(page:replacement.id,stamp:replacement.stamp,x:0,y:0,width:1000,height:1000)
                            }
                        }
                    }
                    Button("Remove handwriting link",role:.destructive) {ink=nil}
                }
            } footer: {
                Text("Only saved pages are available. Drag around a line or select part of the page. Save the task to keep the link.")
            }
        }
    }

    @ViewBuilder private func parts(_ page:InkPage,_ selected:LectureValue.Region)->some View {
        part("Top third",page,selected,0)
        part("Middle third",page,selected,333)
        part("Bottom third",page,selected,666)
    }
    private func part(_ name:LocalizedStringKey,_ page:InkPage,_ selected:LectureValue.Region,_ y:Int)->some View {
        let active=selected.x==0 && selected.width==1000 && selected.y==y && selected.height==(y==666 ? 334:333)
        return Button {select(page,y:y)} label:{
            if active {Label(name,systemImage:"checkmark")} else {Text(name)}
        }
        .accessibilityLabel(Text(name))
        .accessibilityAddTraits(active ? .isSelected:[])
    }

    private func select(_ page:InkPage,y:Int) {
        ink = .init(page:page.id,stamp:page.stamp,x:0,y:y,width:1000,height:y==666 ? 334:333)
    }
}
