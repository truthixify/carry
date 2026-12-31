import SwiftUI
import PDFKit
import PencilKit
import UniformTypeIdentifiers

struct StudyReader:View {
    @Bindable var desk:Desk
    let document:StudyDocument
    private var tool:StudyTool {pane.activeTool}
    @State private var touch=false
    @State private var query=""
    @State private var focusOnOpen=false
    @FocusState private var searchFocused:Bool
    @State private var chosen:StudyQuote?
    @State private var chosenPage:Int?
    @State private var linkOffer:PDFCitation?
    @State private var quoteText=""
    @State private var caption=false
    @State private var words=""
    @State private var message=""
    @State private var prepared:StudyExport?
    @State private var undo:[StudyMark]=[]
    @State private var redo:[StudyMark]=[]
    private var source:StudySource {document.source}
    private var pane:StudyPane {desk.book.studyPane}
    private var pages:[Int:StudyMark] {desk.book.study?.marks[source.id] ?? [:]}
    private var index:Int {pane.page}
    private var citation:StudyCitation? {
        guard chosen==nil,let id=desk.citedParagraph,let value=desk.book.pdfCitation(for:id) else {return nil}
        if value.source==source,value.page==index {return value}
        guard let match=desk.reviewedCitation,match.note==value.note,match.source==source,match.page==index,
              source.file==value.source.file,source.space==value.source.space,
              match.area==value.area,match.fingerprint==value.fingerprint else {return nil}
        return match
    }
    private var canLink:Bool {
        source.local==nil && desk.book.pdfFile(source).map{$0.revision==source.revision && $0.digest==source.digest}==true
    }

    var body:some View {
        VStack(spacing:0) {
            tools.onChange(of:desk.referenceSearch,initial:true) {
                if desk.referenceSearch {
                    showFind(true)
                    desk.referenceSearch=false
                }
            }
            if pane.showFind {
                HStack {
                    TextField("Find text in PDF",text:$query).textFieldStyle(.roundedBorder)
                        .focused($searchFocused)
                        .onAppear {
                            // A restored panel must not steal focus from the draft.
                            if focusOnOpen {searchFocused=true;focusOnOpen=false}
                        }
                        .onSubmit{find()}
                    Button("Find next"){find()}.disabled(query.isEmpty)
                }.padding(8)
            }
            if pane.showPages {previews}
            if !message.isEmpty {Text(message).font(.footnote).padding(6).foregroundStyle(.secondary)}
            if let leaf=document.page(index) {
                let identifier=leaf.fingerprint
                let mark=pages[index] ?? StudyMark(fingerprint:identifier,bounds:leaf.bounds,rotation:leaf.rotation)
                if mark.fingerprint != identifier {
                    Text("This page changed. The older marks remain on their original page.").padding()
                } else {
                    let link=citation
                    let exact=link?.fingerprint==identifier
                    if link != nil {
                        HStack {
                            if exact,desk.reviewedCitation != nil,let id=desk.citedParagraph {
                                VStack(alignment:.leading) {
                                    Text("Matching area").font(.callout.bold())
                                    Button("Back to cited PDF"){desk.followQuote(id)}.font(.footnote)
                                }
                            } else if exact {Text("Cited area").font(.callout.bold())}
                            else {Text("The page layout changed. Check the original PDF.").font(.footnote)}
                            Spacer()
                            Button("Dismiss citation highlight",systemImage:"xmark.circle.fill") {desk.citedParagraph=nil}
                                .labelStyle(.iconOnly).frame(minWidth:44,minHeight:44)
                                .accessibilityLabel("Dismiss citation highlight")
                        }.padding(.horizontal,10)
                    }
                    StudySurface(leaf:leaf,marks:mark,pane:pane,tool:tool,touch:touch,
                        highlight:chosen?.region ?? (exact ? link?.area:nil),
                        changeInk:{data in change(index:leaf.index){$0.ink=data}},
                        select:{area in if let value=leaf.quote(area) {show(value)}},
                        position:{zoom,x,y in
                            guard leaf.index==index,pane.source==source else {return}
                            var next=pane
                            next.zoom=zoom;next.x=x;next.y=y
                            desk.setStudy(next)
                        }).id(source.id+"@"+String(index)).background(Color.shelf)
                    if !mark.caption.isEmpty && chosen==nil {
                        Button {words=mark.caption;caption=true} label:{
                            Label(mark.caption,systemImage:"note.text").frame(maxWidth:.infinity,alignment:.leading)
                        }.font(.footnote).padding(8)
                    }
                    if let chosen {quoteBar(chosen)}
                }
            }
            bottom
        }.onChange(of:index) {
            undo=[];redo=[];linkOffer=nil
            if chosenPage != index {chosen=nil;message=""}
        }
        .onChange(of:desk.book.selected) {chosen=nil;linkOffer=nil;message="";desk.citedParagraph=nil}
        .alert("Add this PDF citation?",isPresented:Binding(
            get:{linkOffer != nil},set:{if !$0 {linkOffer=nil}}),presenting:linkOffer) {offer in
                Button("Add to draft") {
                    guard desk.addPDFCitation(offer) else {message="The note or PDF changed. Review the citation again.";return}
                    chosen=nil
                    message="Citation added to the draft. Save the note to open it on another device."
                }.disabled(!desk.stored || desk.busy)
                Button("Cancel",role:.cancel) {}
        } message:{offer in
            if offer.attaching {Text("This adds the full project PDF to the note. It can appear in exports. Your margin notes and marks stay on this device.")}
            else {Text("This links the quote to the attached PDF. Your margin notes and marks stay on this device.")}
        }
        .alert("Page note",isPresented:$caption){
            TextField("Write a margin note",text:$words)
            Button("Keep note"){change(index:index){$0.caption=words}}.disabled(words.count>140)
            Button("Cancel",role:.cancel){}
        } message:{Text("Up to 140 characters. Included in the marked copy.")}
        .sheet(item:$prepared) {copy in
            ReviewStudyExport(desk:desk,copy:copy) {message=desk.book.region.label("Copy saved to Files.")}
        }
    }
    private var tools:some View {
        ScrollView(.horizontal,showsIndicators:false) {
            HStack(spacing:4) {
                ForEach(StudyTool.allCases,id:\.rawValue){entry in
                    Button {
                        adjust {$0.activeTool=entry}
                        chosen=nil
                        message=""
                    } label:{
                        Label(entry.rawValue,systemImage:entry.symbol).labelStyle(.iconOnly).frame(width:40,height:41)
                            .background(tool==entry ? Color.pine.opacity(0.13):Color.clear,in:RoundedRectangle(cornerRadius:9))
                    }.accessibilityLabel(entry.rawValue).accessibilityAddTraits(entry==tool ? .isSelected:[])
                }
                Menu {
                    Toggle("Draw with finger",isOn:$touch)
                    Button("Page note",systemImage:"note.text"){words=pages[index]?.caption ?? "";caption=true}
                    Button("Find in PDF",systemImage:"magnifyingglass"){showFind(!pane.showFind)}
                    Button("Undo markup",systemImage:"arrow.uturn.backward"){undoEdit()}.disabled(undo.isEmpty)
                    Button("Redo markup",systemImage:"arrow.uturn.forward"){redoEdit()}.disabled(redo.isEmpty)
                    Button("Fit page",systemImage:"arrow.down.right.and.arrow.up.left"){move(index)}
                    Button("Save marked PDF",systemImage:"square.and.arrow.up"){export(true)}
                    Button("Save original PDF",systemImage:"doc"){export(false)}
                } label:{Label("PDF tools",systemImage:"ellipsis.circle").labelStyle(.iconOnly).frame(width:42,height:44)}
            }.padding(.horizontal,6)
        }.frame(height:46)
    }
    private var bottom:some View {
        HStack {
            Button("Previous PDF page",systemImage:"chevron.left"){move(index-1)}.disabled(index<=0)
            Spacer()
            Button {adjust {$0.showPages.toggle()}} label:{
                Text("\(index+1) / \(document.pdf.pageCount)").monospacedDigit()
            }.accessibilityLabel("PDF pages").accessibilityValue("Page \(index+1) of \(document.pdf.pageCount)")
            Spacer()
            Button("Find",systemImage:"magnifyingglass"){showFind(!pane.showFind)}.keyboardShortcut(WorkspaceKey.find.binding)
            Spacer()
            Button("Next PDF page",systemImage:"chevron.right"){move(index+1)}.disabled(index+1>=document.pdf.pageCount)
        }.labelStyle(.iconOnly).buttonStyle(.bordered).padding(8)
    }
    private var previews:some View {
        ScrollView(.horizontal) {
            LazyHStack {
                ForEach(0..<document.pdf.pageCount,id:\.self){offset in
                    Button {move(offset,closePages:true)} label:{
                        VStack {
                            if let leaf=document.page(offset) {Image(uiImage:leaf.render(scale:0.13)).resizable().scaledToFit().frame(width:65,height:70)}
                            Text(String(offset+1)+(pages[offset] != nil ? " •":"")).font(.caption)
                        }.padding(3).background(index==offset ? Color.pine.opacity(0.12):Color.clear)
                    }.accessibilityLabel("Go to PDF page \(offset+1)")
                }
            }.padding(6)
        }.frame(height:108).background(Color.shelf)
    }
    private func show(_ value:StudyQuote,on page:Int?=nil) {
        desk.citedParagraph=nil
        chosenPage=page ?? index
        chosen=value;quoteText=value.text
        if value.text.isEmpty {message="No embedded words in this region. Add a caption."}
    }
    private func quoteBar(_ quote:StudyQuote)->some View {
        VStack(alignment:.leading,spacing:4) {
            if quote.text.isEmpty {TextField("Describe this region",text:$quoteText,axis:.vertical).lineLimit(1...3)}
            else {Text(quote.text).lineLimit(3).textSelection(.enabled).onDrag {
                drag(quote)?.provider() ?? NSItemProvider()
            }}
            ScrollView(.horizontal,showsIndicators:false) {
                HStack {
                    if canLink {
                        Button("Link PDF page") {
                            guard let input=drag(quote),let plan=PDFCitation(input,in:desk.book) else {
                                message="Check the PDF and make room for the citation in this note."
                                return
                            }
                            linkOffer=plan
                        }.disabled(quoteText.isEmpty || !desk.stored || desk.busy || !desk.book.canEdit)
                    }
                    Button(LocalizedStringKey(canLink ? "Quote only":"Insert citation")) {insert(quote)}
                        .disabled(quoteText.isEmpty || !desk.stored || !desk.book.canEdit)
                        .keyboardShortcut(WorkspaceKey.quote.binding)
                    Button("Highlight") {
                        var value=quote;value.text=String(quoteText.prefix(6000))
                        change(index:index){ $0.regions.append(value) }
                        chosen=nil;message=""
                    }
                    Button("Cancel"){chosen=nil;message=""}
                }.buttonStyle(.bordered)
            }
        }.padding(8).font(.callout)
    }
    private func attribution(_ text:String)->String {
        let revision=source.local==nil ? " · revision "+source.revision:" · device copy"
        return text+"\n— "+source.name+" · p. "+String(index+1)+revision
    }
    private func drag(_ region:StudyQuote)->StudyDrag? {
        guard !desk.locked,let leaf=document.page(index),let note=desk.book.selected,desk.book.studyPane.source==source else {return nil}
        let value=attribution(String(quoteText.prefix(6000)))
        let link=StudyCitation(note:note,source:source,page:index,fingerprint:leaf.fingerprint,area:region.region)
        return StudyDrag(owner:desk.book.owner,paragraph:value,link:link)
    }
    private func insert(_ region:StudyQuote) {
        guard let item=drag(region),let link=item.target(in:desk.book) else {message="This note is no longer available.";return}
        guard desk.insertPDFQuote(item.section,link:link) else {message=desk.message;return}
        chosen=nil
        message="Added to the document. Open all sections to revisit the source."
    }
    private func adjust(_ update:(inout StudyPane)->Void) {
        guard !desk.locked,pane.source==source,source.permitted(in:desk.book) else {return}
        var next=pane
        update(&next)
        desk.setStudy(next)
    }
    private func showFind(_ visible:Bool) {
        focusOnOpen=visible && !pane.showFind
        if !focusOnOpen {searchFocused=visible}
        adjust {$0.showFind=visible}
    }
    private func move(_ page:Int,closePages:Bool=false) {
        guard page>=0,page<document.pdf.pageCount else {return}
        adjust {
            $0.move(page)
            if closePages {$0.showPages=false}
        }
    }
    private func change(index:Int,_ mutate:(inout StudyMark)->Void) {
        guard index==self.index,let leaf=document.page(index),desk.book.studyPane.source==source else {return}
        let old=pages[index] ?? leaf.blank()
        var edited=old
        mutate(&edited)
        guard edited != old else {return}
        undo=Array((undo+[old]).suffix(20));redo=[]
        desk.saveStudy(edited,source:source,index:index)
    }
    private func undoEdit() {
        guard let previous=undo.popLast(),let leaf=document.page(index) else {return}
        redo.append(pages[index] ?? leaf.blank())
        desk.saveStudy(previous,source:source,index:index)
    }
    private func redoEdit() {
        guard let next=redo.popLast(),let leaf=document.page(index) else {return}
        undo.append(pages[index] ?? leaf.blank())
        desk.saveStudy(next,source:source,index:index)
    }
    private func find() {
        let word=query.trimmingCharacters(in:.whitespacesAndNewlines)
        guard !word.isEmpty else {return}
        let hits=document.pdf.findString(word,withOptions:.caseInsensitive)
        let targets=hits.compactMap {result -> (Int,StudyQuote)? in
            guard let page=result.pages.first else {return nil}
            let offset=document.pdf.index(for:page)
            guard let leaf=document.page(offset) else {return nil}
            let area=result.bounds(for:page).applying(leaf.mapping).intersection(leaf.rect)
            guard !area.isEmpty else {return nil}
            return (offset,StudyQuote(region:leaf.unit(area),text:result.string ?? word))
        }
        guard !targets.isEmpty else {message="No matching text. Choose Select region on scanned pages.";return}
        var i=targets.firstIndex{$0.0>=index} ?? 0
        if let chosen,let previous=targets.firstIndex(where:{$0.0==index && $0.1.region==chosen.region}) {i=(previous+1)%targets.count}
        let (page,result)=targets[i]
        searchFocused=false
        move(page)
        guard index==page,source==pane.source else {return}
        show(result,on:page)
        message="Match \(i+1) of \(targets.count)"
    }
    private func export(_ annotated:Bool) {
        guard !desk.locked,desk.session?.expired != true,
              let copy=StudyExport(document,marked:annotated,in:desk.book) else {
            message=desk.book.region.label("The note, PDF or access changed. Open the PDF again.")
            return
        }
        message=""
        prepared=copy
    }
}
