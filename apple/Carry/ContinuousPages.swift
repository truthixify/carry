import SwiftUI

// Reading has a per-window place of its own. Only "Write on page" moves
// the active canvas. Neither operation changes an accepted revision.
struct ContinuousPages:View {
    let desk:Desk
    let note,owner:String
    let finish:()->Void
    @State private var position:String?
    @Environment(\.scenePhase) private var phase

    init(desk:Desk,note:String,finish:@escaping ()->Void) {
        self.desk=desk
        self.note=note
        owner=desk.book.owner
        self.finish=finish
    }
    private var available:Bool {
        !desk.locked && desk.book.owner==owner && desk.book.selected==note && desk.session?.expired != true
    }
    private var pages:[InkPage] { desk.book.visiblePages }
    private func remember() {
        guard available,desk.stored,let position,desk.book.readingPages?[note] != position,
              pages.contains(where:{$0.id==position}) else {return}
        desk.changeBook(clearMessage:false) {$0.rememberReading(position)}
    }
    var body:some View {
        Group {
            if available {
                ScrollViewReader { proxy in
                    ScrollView {
                        LazyVStack(spacing:24) {
                            ForEach(Array(pages.enumerated()),id:\.element.id) { index,page in
                                sheet(page,number:index+1)
                                    .id(page.id)
                                    .task(id:page.stamp) {
                                        if available {desk.preparePage(page,note:note)}
                                    }
                            }
                        }
                        .scrollTargetLayout()
                        .padding(14)
                    }
                    .scrollPosition(id:$position,anchor:.top)
                    .onAppear {
                        // Initial layout can replace the binding with the first
                        // visible row before an iPad sheet has finished sizing.
                        if let saved=desk.book.readingPage {
                            position=saved
                            proxy.scrollTo(saved,anchor:.top)
                        }
                    }
                }
            } else {PrivacyCover()}
        }
        .navigationTitle("Continuous reading")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement:.confirmationAction) {
                Button("Done") {remember();finish()}
            }
        }
        .onDisappear {remember()}
        .onChange(of:phase) {_,value in if value != .active {remember()}}
        .accessibilityHidden(phase != .active || !available)
        .overlay {if phase != .active || !available {PrivacyCover()}}
    }

    private func sheet(_ page:InkPage,number:Int)->some View {
        let labels=desk.book.sections.labels(on:page.id)
        let photos=desk.photos
        let missingPhoto=labels.compactMap(\.photoLink).contains{photos[$0.id]==nil}
        return VStack(alignment:.leading,spacing:8) {
            HStack {
                Text("Page \(number)").foregroundStyle(.secondary)
                if !page.label.isEmpty {Text(page.label).fontWeight(.medium)}
                Spacer()
                Button {
                    guard available,let current=pages.first(where:{$0.id==page.id}) else {return}
                    position=current.id
                    remember()
                    desk.showPage(current)
                    finish()
                } label:{
                    Label("Write",systemImage:"pencil.tip")
                }
                .accessibilityLabel("Write on page \(number)")
                .accessibilityIdentifier("reader.write.\(number)")
            }
            PagePreview(page:page,sections:labels,photos:photos)
                .frame(maxWidth:.infinity)
                .accessibilityValue(labels.filter{$0.kind=="sticker"}.map(\.bodyText).joined(separator:"\n"))
            if missingPhoto {Label("Some photos are unavailable on this device.",systemImage:"photo.badge.exclamationmark")}
        }.frame(maxWidth:800)
    }
}
