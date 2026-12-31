import SwiftUI
import PencilKit

struct ReviewStudyRevision:View {
    @Bindable var desk:Desk
    let plan:StudyRevision
    @State var choices:[Int:Int]
    @State private var problem=false
    @Environment(\.dismiss) private var dismiss

    private var pages:[Int] {
        var pages=plan.marks.keys.sorted()
        if let focus=plan.point?.page {
            pages.removeAll{$0==focus}
            pages.insert(focus,at:0)
        }
        return pages
    }

    var body:some View {
        NavigationStack {
            Form {
                Section("New PDF revision") {
                    Text(verbatim:plan.updated.source.name).font(.headline)
                    Text("Only pages with a single match are paired. You can change the destination or leave marks on the earlier PDF.")
                    if plan.point?.citation != nil {
                        if plan.matchingPage != nil {
                            Text("The same passage is in the new PDF. The citation still opens the original.")
                        } else {
                            Text("No single matching page. The citation stays on the original PDF.")
                        }
                    }
                    if problem {Text("Your earlier marks are intact. Check access, storage and page choices.").foregroundStyle(.red)}
                }
                ForEach(pages,id:\.self){index in
                    Section("Earlier page \(index+1)") {comparison(index)}
                }
            }
            .navigationTitle("Review changes").navigationBarTitleDisplayMode(.inline)
            .toolbar {ToolbarItem(placement:.cancellationAction){Button("Cancel"){dismiss()}}}
            .safeAreaInset(edge:.bottom) {
                Button(choices.isEmpty ? "Open new PDF without copying":"Open PDF and copy selected marks") {
                    if desk.applyRevision(plan,choices:choices) {dismiss()}
                    else {problem=true}
                }.buttonStyle(.borderedProminent).controlSize(.large).padding()
                    .frame(maxWidth:.infinity).background(.regularMaterial)
            }
        }
    }

    @ViewBuilder private func comparison(_ index:Int)->some View {
        let old=plan.marks[index]
        let focus=plan.point?.page==index
        let area=focus ? plan.point?.citation?.area:nil
        let destination=choices[index] ?? (focus ? plan.matchingPage:nil)
        let originalOnly=choices[index]==nil
        if old != nil,plan.proposed[index]==nil {
            Label("Check this page before choosing a match.",systemImage:"questionmark.circle")
        }
        let transferred=choices[index].flatMap{try? plan.transferred(index,to:$0)}
        HStack(spacing:12) {
            if let leaf=plan.earlier.page(index) {thumbnail(leaf,mark:old,area:area)}
            if let target=destination,let leaf=plan.updated.page(target) {
                thumbnail(leaf,mark:transferred ?? plan.existing[target],area:target==plan.matchingPage ? area:nil)
            }
        }.frame(height:160)
        if let target=destination {
            Text("Earlier page \(index+1) → New page \(target+1)").font(.callout)
        }
        if let old {
            if !old.caption.isEmpty {Label(old.caption,systemImage:"note.text").font(.footnote)}
            Picker("New page",selection:Binding(get:{choices[index] ?? -1},set:{choices[index]=$0<0 ? nil:$0;problem=false})) {
                Text("Keep only on earlier PDF").tag(-1)
                ForEach(0..<plan.updated.pdf.pageCount,id:\.self){i in
                    let occupied=plan.existing[i] != nil || (choices.values.contains(i) && choices[index] != i)
                    Text("Page \(i+1)").tag(i).disabled(occupied)
                }
            }
            if !originalOnly,transferred==nil {
                Text("The marks do not fit this page. Choose another page or keep them on the original.")
                    .foregroundStyle(.red)
            }
        }
    }

    private func thumbnail(_ leaf:StudyLeaf,mark:StudyMark?,area:CGRect?)->some View {
        let format=UIGraphicsImageRendererFormat()
        format.scale=0.45
        format.opaque=true
        let image=UIGraphicsImageRenderer(size:leaf.rect.size,format:format).image{canvas in
            leaf.paint(in:canvas.cgContext)
            if let mark {
                leaf.paintRegions(mark.regions)
                if !mark.ink.isEmpty,let drawing=try? PKDrawing(data:mark.ink) {
                    drawing.image(from:leaf.rect,scale:0.5).draw(in:leaf.rect)
                }
            }
            if let area {
                let box=leaf.expand(area)
                UIColor.systemOrange.withAlphaComponent(0.3).setFill()
                canvas.cgContext.fill(box)
                canvas.cgContext.setStrokeColor(UIColor.systemOrange.cgColor)
                canvas.cgContext.stroke(box,width:5)
            }
        }
        return Image(uiImage:image).resizable().scaledToFit()
            .frame(maxWidth:.infinity).accessibilityLabel("Page \(leaf.index+1)")
    }
}
