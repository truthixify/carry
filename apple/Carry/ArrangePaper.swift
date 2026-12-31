import PencilKit
import SwiftUI

struct ArrangePaper:View {
    let desk:Desk
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var phase
    @State private var base:PaperArrangement?
    @State private var edit:PaperArrangement?
    @State private var past=[PaperArrangement]()
    @State private var future=[PaperArrangement]()
    @State private var area:CGRect?
    @State private var moving=false
    @State private var delta=CGSize.zero
    @State private var includeInk=true
    @State private var includeLabels=true
    @State private var message=""
    @State private var discard=false
    @State private var choices:PaperArrangement?

    var body:some View {
        NavigationStack {
            VStack(spacing:8) {
                if let edit {
                    tools(edit)
                    if !message.isEmpty {Text(message).font(.callout).foregroundStyle(.secondary).padding(.horizontal)}
                    sheet(edit)
                    actions(edit)
                } else { ContentUnavailableView("Drawing unavailable",systemImage:"pencil.slash") }
            }
            .background(Color.shelf)
            .navigationTitle("Arrange selection").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement:.cancellationAction) {
                    Button("Cancel") { if past.isEmpty {dismiss()} else {discard=true} }
                }
                ToolbarItem(placement:.confirmationAction) {
                    Button("Apply") {save()}.disabled(edit==nil || edit?.cut==true || !desk.stored)
                }
            }
            .confirmationDialog("Discard changes to this selection?",isPresented:$discard,titleVisibility:.visible) {
                Button("Discard changes",role:.destructive){dismiss()}
            }
        }
        .onAppear { if base==nil {base=try? PaperArrangement(from:desk.book);edit=base} }
        .sheet(item:$choices) { source in
            if !desk.locked,desk.book.owner==source.owner,desk.book.selected==source.note {
                PaperItemPicker(source:source) { ink,labels in
                    guard var update=edit else {return}
                    do {
                        try update.selectItems(from:source,ink:ink,labels:labels)
                        replace(update)
                    } catch {message="The page changed. Choose the items again."}
                }
            } else {PrivacyCover()}
        }
        .onChange(of:desk.locked) {_,locked in if locked {choices=nil;dismiss()}}
        .accessibilityHidden(phase != .active || desk.locked)
        .overlay { if phase != .active || desk.locked {PrivacyCover()} }
    }

    private func tools(_ current:PaperArrangement)->some View {
        HStack {
            Menu {
                ForEach(current.pages.indices,id:\.self) {index in
                    Button(current.pages[index].label.isEmpty ? "Page \(index+1)":current.pages[index].label) {
                        do {
                            try edit?.open(index)
                            area=nil;moving=false;message=""
                        } catch {message="Couldn’t open that page. Choose a different one."}
                    }
                }
            } label:{Text("\(current.active+1)/\(current.pages.count)").monospacedDigit();Image(systemName:"chevron.down")}
                .accessibilityLabel("Choose sheet").accessibilityValue(Text("Page \(current.active+1) of \(current.pages.count)"))
            Spacer()
            Picker("Mode",selection:$moving) {
                Text("Select").tag(false)
                Text("Move").tag(true)
            }.pickerStyle(.segmented).frame(maxWidth:228)
            Spacer()
            Button("Undo",systemImage:"arrow.uturn.backward") {
                if let prior=past.popLast() {future.append(current);replace(prior)}
            }.disabled(past.isEmpty).labelStyle(.iconOnly).keyboardShortcut("z")
            Button("Redo",systemImage:"arrow.uturn.forward") {
                if let next=future.popLast() {past.append(current);replace(next)}
            }.disabled(future.isEmpty).labelStyle(.iconOnly).keyboardShortcut("z",modifiers:[.command,.shift])
        }.padding(.horizontal,16).padding(.top,6)
    }
    private func sheet(_ current:PaperArrangement)->some View {
        let group=current.group
        return GeometryReader { proxy in
            let scale=min(proxy.size.width/InkPage.size.width,proxy.size.height/InkPage.size.height)
            ZStack(alignment:.topLeading) {
                PagePreview(page:preview(current.page),sections:current.sections,photos:desk.photos)
                    .allowsHitTesting(false)
                if let box=area ?? (group.count>0 ? group.bounds:nil) {
                    let drawn=box.applying(CGAffineTransform(scaleX:scale,y:scale))
                    Rectangle().fill(Color.pine.opacity(0.1))
                        .overlay(Rectangle().stroke(Color.pine,style:StrokeStyle(lineWidth:1.6,dash:[5,3])))
                        .frame(width:drawn.width,height:drawn.height)
                        .offset(x:drawn.minX+delta.width,y:drawn.minY+delta.height)
                }
            }
            .frame(width:InkPage.size.width*scale,height:InkPage.size.height*scale)
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance:3).onChanged { value in
                if moving {delta=value.translation}
                else {
                    area=CGRect(origin:value.startLocation,size:value.translation).standardized
                        .applying(CGAffineTransform(scaleX:1/scale,y:1/scale))
                }
            }.onEnded { value in
                if moving {
                    let distance=CGSize(width:value.translation.width/scale,height:value.translation.height/scale)
                    change {try $0.arrange(shift:distance)}
                } else if let area {
                    edit?.select(area,includeInk:includeInk,includeLabels:includeLabels)
                    moving=(edit?.group.count ?? 0)>0
                    message=moving ? "":"Draw a box around ink, text or photos."
                }
                area=nil
                delta = .zero
            })
            .frame(maxWidth:.infinity,maxHeight:.infinity)
        }.padding(.horizontal,10)
    }

    private func preview(_ page:InkPage)->InkPage {
        var value=page
        if value.preview.isEmpty {value.preview=previews[page.stamp] ?? Data()}
        return value
    }
    @State private var previews=[String:Data]()

    private func actions(_ current:PaperArrangement)->some View {
        let count=current.group.count
        return VStack(spacing:6) {
            Group {
                if current.cut {Text("Choose a page and paste to finish moving.")}
                else if count==0 {Text("Draw a box or choose items from Selection.")}
                else {Text("\(count) selected · Drag or use Align and layer")}
            }.font(.footnote).foregroundStyle(.secondary).multilineTextAlignment(.center)
            ScrollView(.horizontal,showsIndicators:false) {
                HStack(spacing:12) {
                    Menu {
                        Button("Choose items",systemImage:"list.bullet") {choices=current}
                            .keyboardShortcut("s",modifiers:[.command,.shift])
                        Button("Clear selection",systemImage:"xmark") {
                            edit?.select(.null)
                            moving=false
                            area=nil
                            message=""
                        }.disabled(count==0)
                        Divider()
                        Toggle("Include ink",isOn:$includeInk)
                        Toggle("Include text and photos",isOn:$includeLabels)
                        Button("Select all on page") {
                            edit?.select(CGRect(origin:.zero,size:InkPage.size),includeInk:includeInk,includeLabels:includeLabels)
                            moving=(edit?.group.count ?? 0)>0
                        }.disabled(!includeInk && !includeLabels)
                    } label: {Label("Selection",systemImage:"square.dashed")}
                    Button("Copy",systemImage:"doc.on.doc") {change{try $0.copy()}}
                        .disabled(count==0 || current.cut).keyboardShortcut("c")
                    Button("Cut",systemImage:"scissors") {change{try $0.copy(cutting:true)}}
                        .disabled(count==0 || current.cut).keyboardShortcut("x")
                    Button("Paste",systemImage:"doc.on.clipboard") {change{try $0.paste()}}
                        .disabled(current.clipboard==nil).keyboardShortcut("v")
                    Group {
                        Button("Rotate",systemImage:"rotate.right") {change{try $0.arrange(turns:1)}}
                        Button("Smaller",systemImage:"arrow.down.right.and.arrow.up.left") {change{try $0.arrange(factor:0.9)}}
                        Button("Larger",systemImage:"arrow.up.left.and.arrow.down.right") {change{try $0.arrange(factor:1.1)}}
                        Menu {
                            Button("Center on sheet") {
                                let bounds=current.group.bounds
                                change{try $0.arrange(shift:CGSize(width:384-bounds.midX,height:512-bounds.midY))}
                            }
                            Button("Align left margin") {
                                let x=current.group.bounds.minX
                                change{try $0.arrange(shift:CGSize(width:64-x,height:0))}
                            }
                            Button("Move left") {change{try $0.arrange(shift:CGSize(width:-8,height:0))}}
                            Button("Move right") {change{try $0.arrange(shift:CGSize(width:8,height:0))}}
                            Button("Move up") {change{try $0.arrange(shift:CGSize(width:0,height:-8))}}
                            Button("Move down") {change{try $0.arrange(shift:CGSize(width:0,height:8))}}
                            Section("Within ink and object layers") {
                                Button("Bring to front"){change{try $0.arrange(order:.front)}}
                                Button("Send to back"){change{try $0.arrange(order:.back)}}
                            }
                        } label: {Label("Align and layer",systemImage:"square.3.layers.3d")}
                    }.disabled(count==0)
                }.buttonStyle(.bordered).padding(.horizontal)
            }
        }.padding(.bottom,8)
        .task(id:current.page.stamp) {
            let page=current.page
            guard page.preview.isEmpty,previews[page.stamp]==nil else {return}
            do {
                let image=try await InkRenderer.shared.preview(page)
                if !Task.isCancelled {previews=[page.stamp:image]}
            } catch {if !Task.isCancelled {message="This drawing couldn’t be displayed."}}
        }
    }
    private func replace(_ next:PaperArrangement) {
        edit=next
        moving=next.group.count>0
        delta = .zero;area=nil;message=""
    }
    private func change(_ action:(inout PaperArrangement)throws->Void) {
        guard let original=edit else {return}
        var next=original
        do {
            try action(&next)
            if past.count>=30 {past.removeFirst()}
            past.append(original)
            future=[]
            replace(next)
        } catch {message="Keep the selection within the sheet. Try shrinking or centering it first."}
    }
    private func save() {
        guard let base,let edit else {return}
        do {try desk.arrange(edit,from:base);dismiss()}
        catch CarryIssue.unconfirmed {message="The note changed. Close and reopen to start from the latest page."}
        catch {message="Couldn’t save locally. Check storage and try again."}
    }
}
