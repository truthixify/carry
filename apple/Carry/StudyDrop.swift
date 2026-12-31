import SwiftUI
import UniformTypeIdentifiers

struct StudyDrag:Codable {
    static let type="app.carrynotes.study-citation"
    let owner:String
    let paragraph:String
    let link:StudyCitation

    func provider()->NSItemProvider {
        // Only the visible text is available if a user drags the excerpt to another app.
        let provider=NSItemProvider(object:paragraph as NSString)
        provider.registerDataRepresentation(forTypeIdentifier:Self.type,visibility:.ownProcess) { complete in
            do {complete(try JSONEncoder().encode(self),nil)} catch {complete(nil,error)}
            return nil
        }
        return provider
    }
    func target(in book:Notebook)->StudyCitation? {
        guard book.owner==owner,let note=book.selected,book.canEdit,book.sections.count<500,
              link.source.permitted(in:book),link.page>=0,paragraph.utf16.count<=16000,
              !paragraph.isEmpty,!link.area.isEmpty,CGRect(x:0,y:0,width:1,height:1).contains(link.area) else {return nil}
        return StudyCitation(note:note,source:link.source,page:link.page,fingerprint:link.fingerprint,area:link.area)
    }
    var section:SectionBlock {SectionBlock.block("text",text:paragraph).setting("style",.string("quote"))}
}

struct DeskDrop:ViewModifier {
    let desk:Desk
    @State private var active=false
    @State private var attempt:String?
    @State private var load:Progress?
    @State private var quote:StudyDrag?
    @State private var file:PickedSource?
    @State private var confirming=false
    private var location:[String] {[desk.book.owner,desk.book.selected ?? "",desk.book.studyScope ?? ""]}
    private var allowed:[String] {[StudyDrag.type]+PickedSource.types.map(\.identifier)}
    func body(content:Content)->some View {
        content
            .onDrop(of:allowed,isTargeted:$active,perform:drop)
            .overlay {
                if active {
                    RoundedRectangle(cornerRadius:14).strokeBorder(Color.pine,style:StrokeStyle(lineWidth:3,dash:[9,7]))
                        .padding(6).allowsHitTesting(false)
                }
            }
            .safeAreaInset(edge:.bottom) {
                if load != nil {
                    HStack {
                        ProgressView()
                        Text("Reading drop…")
                        Spacer()
                        Button("Cancel",action:cancel)
                    }.padding(10).background(.bar)
                }
            }
            .confirmationDialog(quote != nil ? "Add cited passage to \(desk.book.title.noteTitle)?":"Keep \(file?.name ?? "file") on this device?",
                                isPresented:$confirming,titleVisibility:.visible) {
                if let quote {
                    if let offer=PDFCitation(quote,in:desk.book) {
                        Button(LocalizedStringKey(offer.attaching ? "Attach PDF and link page":"Link PDF page")) {
                            defer {cancel()}
                            if !desk.addPDFCitation(offer) {desk.message="The note or PDF changed. Review the citation again."}
                        }.disabled(!desk.stored || desk.busy)
                    }
                    Button("Insert citation") {
                        defer {cancel()}
                        guard let link=quote.target(in:desk.book),desk.stored else {desk.message="Choose a note in the source project.";return}
                        desk.insertPDFQuote(quote.section,link:link)
                    }
                }
                if let file {
                    Button("Review in Files, camera & voice") {
                        defer {cancel()}
                        guard !desk.locked else {return}
                        do {
                            _=try desk.inboxFiles.keep(file,origin:"picked")
                            desk.panel = .intake
                        } catch {desk.message="Couldn’t keep the file. Check storage and try again."}
                    }
                }
                Button("Cancel",role:.cancel,action:cancel)
            } message:{
                if let quote { Text(String(quote.paragraph.prefix(280))) }
                else {Text("A local copy stays here until you choose a workspace destination.")}
            }
            .onChange(of:location) { cancel() }
            .onDisappear(perform:cancel)
    }
    private func cancel() {
        attempt=nil
        load?.cancel()
        load=nil
        quote=nil
        file=nil
        confirming=false
    }
    private func drop(_ providers:[NSItemProvider])->Bool {
        guard !desk.locked,desk.stored,load==nil,!confirming else {return false}
        guard providers.count==1,let provider=providers.first else {
            desk.message="Drop one file or passage at a time."
            return false
        }
        let id=newID()
        let scope=location
        attempt=id
        if provider.hasItemConformingToTypeIdentifier(StudyDrag.type) {
            load=provider.loadDataRepresentation(forTypeIdentifier:StudyDrag.type) {data,_ in
                Task {@MainActor in
                    guard attempt==id,scope==location,!desk.locked else {return}
                    load=nil
                    guard let data,data.count<=100_000,let item=try? JSONDecoder().decode(StudyDrag.self,from:data),
                          item.target(in:desk.book) != nil else {
                        desk.message="This citation needs an editable note in the same project."
                        return
                    }
                    quote=item
                    confirming=true
                }
            }
            return true
        }
        guard let type=PickedSource.types.first(where:{provider.hasItemConformingToTypeIdentifier($0.identifier)}) else {return false}
        load=provider.loadFileRepresentation(forTypeIdentifier:type.identifier) {url,_ in
            // The provider owns the temporary URL only for the duration of this callback.
            let item=url.flatMap{try? PickedSource.read($0)}
            Task {@MainActor in
                guard attempt==id,scope==location,!desk.locked else {return}
                load=nil
                guard let item else {
                    desk.message="Couldn’t read that drop. Download the file in Files and choose Open a file. The limit is 8 MB."
                    return
                }
                file=item
                confirming=true
            }
        }
        return true
    }
}
