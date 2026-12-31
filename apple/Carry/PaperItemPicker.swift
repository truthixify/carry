import PencilKit
import SwiftUI

// A list gives the same selection control as a drag even when strokes
// overlap. Only the chosen indexes leave the sheet. Apply still commits
// the arrangement after checking the underlying note and page versions.
struct PaperItemPicker:View {
    let source:PaperArrangement
    let commit:(IndexSet,Set<String>)->Void
    private let strokes:[PKStroke]
    private let labels:[SectionBlock]
    @State private var ink:IndexSet
    @State private var objects:Set<String>
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var phase

    init(source:PaperArrangement,commit:@escaping(IndexSet,Set<String>)->Void) {
        self.source=source
        self.commit=commit
        strokes=source.drawing.strokes
        labels=source.sections.labels(on:source.page.id)
        _ink=State(initialValue:source.selection)
        _objects=State(initialValue:source.objects)
    }

    var body:some View {
        NavigationStack {
            List {
                Section {
                    Button("Select all on page") {
                        ink=IndexSet(integersIn:strokes.indices)
                        objects=Set(labels.map(\.key))
                    }.keyboardShortcut("a").disabled(strokes.count+labels.count==ink.count+objects.count)
                    Button("Clear selection") {ink=[];objects=[]}
                        .disabled(ink.isEmpty && objects.isEmpty)
                } header:{
                    Text("Page \(source.active+1) of \(source.pages.count)")
                } footer:{
                    Text("\(ink.count+objects.count) selected")
                        .accessibilityIdentifier("paper.picked")
                }
                if !labels.isEmpty {
                    Section("Text and photos") {
                        ForEach(labels.indices,id:\.self) {i in
                            let label=labels[i]
                            let marked=objects.contains(label.key)
                            choice(marked) {
                                if marked {objects.remove(label.key)} else {objects.insert(label.key)}
                            } label:{
                                item(label.paperFrame) {
                                    if label.photoLink != nil {Text("Photo \(i+1)")}
                                    else {Text(verbatim:label.bodyText).lineLimit(3)}
                                }
                            }
                            .accessibilityIdentifier("paper.object.\(i)")
                        }
                    }
                }
                if !strokes.isEmpty {
                    Section("Ink") {
                        ForEach(strokes.indices,id:\.self) {i in
                            let stroke=strokes[i]
                            let marked=ink.contains(i)
                            choice(marked) {
                                if marked {ink.remove(i)} else {ink.insert(i)}
                            } label:{
                                item(stroke.renderBounds) {
                                    Text("Stroke \(i+1)") + Text(" · ") + Text(tool(stroke))
                                }
                            }
                            .accessibilityIdentifier("paper.stroke.\(i)")
                        }
                    }
                }
                if strokes.isEmpty && labels.isEmpty {
                    Text("This page has no strokes, text or photos.")
                }
            }
            .navigationTitle("Choose items").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement:.cancellationAction) {Button("Cancel"){dismiss()}}
                ToolbarItem(placement:.confirmationAction) {
                    Button("Done") {commit(ink,objects);dismiss()}
                        .accessibilityIdentifier("paper.done")
                }
            }
        }
        .tint(.pine)
        .accessibilityHidden(phase != .active)
        .overlay {if phase != .active {PrivacyCover()}}
    }

    private func choice<Content:View>(_ selected:Bool,action:@escaping()->Void,
                                       @ViewBuilder label:()->Content)->some View {
        Button(action:action) {
            HStack {
                label()
                Spacer(minLength:8)
                Image(systemName:selected ? "checkmark.circle.fill":"circle")
                    .font(.title3).foregroundStyle(selected ? Color.pine:Color.secondary)
                    .accessibilityHidden(true)
            }.frame(maxWidth:.infinity,minHeight:44,alignment:.leading)
                .contentShape(Rectangle())
        }
        .foregroundStyle(.primary)
        .accessibilityAddTraits(selected ? .isSelected:[])
    }

    private func tool(_ stroke:PKStroke)->LocalizedStringKey {
        switch stroke.ink.inkType {
        case .pen:return "Pen"
        case .pencil:return "Pencil"
        case .marker:return "Highlighter"
        default:return "Ink"
        }
    }
    private func item<V:View>(_ frame:CGRect,@ViewBuilder title:()->V)->some View {
        HStack(spacing:12) {
            Canvas {context,size in
                let page=CGRect(origin:.zero,size:size).insetBy(dx:1,dy:1)
                context.stroke(Path(roundedRect:page,cornerRadius:3),with:.color(.secondary),lineWidth:1)
                let box=frame.intersection(CGRect(origin:.zero,size:InkPage.size))
                guard !box.isNull else {return}
                let sx=page.width/InkPage.size.width,sy=page.height/InkPage.size.height
                let marker=CGRect(x:page.minX+box.minX*sx,y:page.minY+box.minY*sy,
                                  width:max(3,box.width*sx),height:max(3,box.height*sy))
                context.fill(Path(roundedRect:marker.intersection(page),cornerRadius:1),with:.color(.pine))
            }.frame(width:33,height:44).accessibilityHidden(true)
            VStack(alignment:.leading,spacing:4) {
                title()
                Text(Self.position(frame)).font(.footnote).foregroundStyle(.secondary)
            }
        }.accessibilityElement(children:.combine)
    }

    static func position(_ rect:CGRect)->LocalizedStringKey {
        let x=rect.midX/InkPage.size.width,y=rect.midY/InkPage.size.height
        if y<1.0/3 {return x<1.0/3 ? "Top left":x>2.0/3 ? "Top right":"Top center"}
        if y>2.0/3 {return x<1.0/3 ? "Bottom left":x>2.0/3 ? "Bottom right":"Bottom center"}
        return x<1.0/3 ? "Middle left":x>2.0/3 ? "Middle right":"Center"
    }
}
