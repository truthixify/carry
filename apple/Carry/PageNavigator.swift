import SwiftUI

struct PagePreview: View {
    let page: InkPage
    var sections:[SectionBlock]=[]
    var photos:[String:Data]=[:]
    var body: some View {
        Group {
            if let image = UIImage(data:page.preview) {
                Image(uiImage:image).resizable().scaledToFit().overlay {
                    Canvas { context, size in
                        let scale=size.width/InkPage.size.width
                        context.scaleBy(x:scale,y:scale)
                        for label in sections.labels(on:page.id) {
                            var local=context
                            let frame=label.paperFrame
                            local.translateBy(x:frame.midX,y:frame.midY)
                            local.rotate(by:.degrees(Double(label.paperTurns)*90))
                            let w=label.paperTurns%2==0 ? frame.width:frame.height
                            let h=label.paperTurns%2==0 ? frame.height:frame.width
                            let region=CGRect(x:-w/2,y:-h/2,width:w,height:h)
                            local.clip(to:Path(region))
                            if let photo=label.photoLink,let bytes=photos[photo.id],let image=UIImage(data:bytes) {
                                let box=region
                                let ratio=min(box.width/image.size.width,box.height/image.size.height)
                                let w=image.size.width*ratio,h=image.size.height*ratio
                                local.draw(Image(uiImage:image),in:CGRect(x:box.midX-w/2,y:box.midY-h/2,width:w,height:h))
                                continue
                            }
                            local.draw(Text(label.photoLink?.name ?? label.bodyText).font(.system(size:label.paperSize,weight:.medium)).foregroundColor(.black),
                                         in:region)
                        }
                    }.allowsHitTesting(false)
                }
            } else if page.preview.isEmpty {
                ProgressView("Preparing page")
            } else {
                Label("Preview unavailable",systemImage:"photo")
            }
        }
        .aspectRatio(0.75,contentMode:.fit)
        .background(Color.shelf,in:RoundedRectangle(cornerRadius:5))
        .overlay(RoundedRectangle(cornerRadius:5).stroke(Color.secondary.opacity(0.28)))
        .accessibilityLabel(page.title)
    }
}

struct PageNavigator: View {
    @Bindable var desk: Desk
    let note: String
    let initial: InkPage
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var phase
    @State private var rename: InkPage?
    @State private var caption = ""
    @State private var removing: InkPage?
    @State private var export: InkPage?
    private var pages: [InkPage] { desk.book.visiblePages }
    private var removed: [InkPage] { desk.book.pages.filter(\.removed) }

    private func previewStatus(_ page:InkPage) -> String {
        if page.preview.isEmpty { return "Preparing page" }
        return UIImage(data:page.preview) == nil ? "Preview unavailable" : "Preview ready"
    }

    var body: some View {
        NavigationStack {
            List {
                if !pages.isEmpty {
                    NavigationLink {
                        ContinuousPages(desk:desk,note:note) {dismiss()}
                    } label: {
                        Label("Read continuously",systemImage:"scroll")
                    }
                }
                Section("Notebook") {
                    if pages.isEmpty && desk.book.pages.count < 100 {
                        Button("Keep this blank page",systemImage:"doc.badge.plus") {
                            desk.putPage(initial,in:note)
                        }
                    }
                    ForEach(Array(pages.enumerated()),id:\.element.id) { number,page in
                        HStack(spacing:16) {
                            Button {
                                desk.showPage(page)
                                dismiss()
                            } label: {
                                HStack(spacing:16) {
                                    PagePreview(page:page,sections:desk.book.sections,photos:desk.photos).frame(width:82)
                                    VStack(alignment:.leading,spacing:6) {
                                        Text(page.label.isEmpty ? "Page \(number+1)" : page.label)
                                            .font(.headline).lineLimit(2)
                                        Text("\(number+1) · \(page.paper.title)").font(.subheadline).foregroundStyle(.secondary)
                                    }
                                    Spacer()
                                    if desk.book.activePage?.id == page.id { Image(systemName:"checkmark.circle.fill") }
                                }.contentShape(Rectangle())
                            }.buttonStyle(.borderless)
                            .accessibilityIdentifier("Open page \(number+1)")
                            .accessibilityLabel(page.label.isEmpty ? "Page \(number+1)" : page.label)
                            .accessibilityValue("\(number+1) of \(pages.count), \(page.paper.title), \(previewStatus(page))")
                            .accessibilityAddTraits(desk.book.activePage?.id == page.id ? .isSelected : [])
                            Menu {
                                Button("Rename page",systemImage:"pencil") { caption = page.label; rename = page }
                                Button("Move up",systemImage:"arrow.up") { desk.reorderPage(page,by:-1) }.disabled(number == 0)
                                Button("Move down",systemImage:"arrow.down") { desk.reorderPage(page,by:1) }.disabled(number+1 == pages.count)
                                Button("Duplicate page",systemImage:"doc.on.doc") {
                                    var another = page.duplicate()
                                    another.rank = (desk.book.pages.last?.rank ?? 0)+1
                                    desk.putPage(another,in:note)
                                    let labels=desk.book.sections.labels(on:page.id).map{
                                        $0.setting("id",.string(newID())).setting("page",.string(another.id))
                                    }
                                    if !labels.isEmpty { desk.documentChange(desk.book.sections+labels,command:"insert") }
                                }.disabled(desk.book.pages.count>=100 ||
                                    desk.book.sections.count+desk.book.sections.labels(on:page.id).count>500)
                                Button("Export page",systemImage:"square.and.arrow.up") {export=page}
                                Button("Remove page",systemImage:"trash",role:.destructive) { removing = page }
                            } label: {
                                Image(systemName:"ellipsis.circle").font(.title3).frame(width:44,height:44)
                            }.accessibilityLabel("Options for page \(number+1)")
                        }.padding(.vertical,6)
                        .task(id:page.stamp) { desk.preparePage(page,note:note) }
                    }
                }
                if !removed.isEmpty {
                    Section("Removed pages") {
                        ForEach(removed) { page in
                            HStack {
                                PagePreview(page:page,sections:desk.book.sections,photos:desk.photos).frame(width:56)
                                Text(page.title)
                                Spacer()
                                Button("Restore page") {
                                    var restored = page
                                    restored.removed = false
                                    desk.putPage(restored,in:note)
                                }
                            }.task(id:page.stamp) { desk.preparePage(page,note:note) }
                        }
                    }
                }
            }
            .sheet(item:$export) {page in SheetCopies(desk:desk,note:note,first:page.id)}
            .navigationTitle("Notebook pages").navigationBarTitleDisplayMode(.inline)
            .toolbar { Button("Done") { dismiss() } }
            .alert("Rename page",isPresented:Binding(get:{rename != nil},set:{if !$0 { rename = nil }}),presenting:rename) { item in
                TextField("Page name",text:$caption)
                Button("Save") {
                    var updated = item
                    updated.label = caption.trimmingCharacters(in:.whitespacesAndNewlines)
                    desk.putPage(updated,in:note,focus:false)
                }.disabled(caption.utf16.count > 100)
                Button("Cancel",role:.cancel) {}
            }
            .confirmationDialog("Remove this page?",isPresented:Binding(get:{removing != nil},set:{if !$0 { removing = nil }}),
                                titleVisibility:.visible,presenting:removing) { item in
                Button("Remove page",role:.destructive) {
                    var removed = item
                    removed.removed = true
                    desk.putPage(removed,in:note)
                }
            } message: { _ in Text("You can restore it from Removed pages.") }
            .overlay { if phase != .active || desk.locked { PrivacyCover() } }
        }
    }
}
