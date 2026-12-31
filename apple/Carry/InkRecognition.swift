import SwiftUI
import Vision
import UniformTypeIdentifiers

// Only an explicitly accepted paragraph carries its location to the service.
// Candidate words and confidence values live for the lifetime of the search sheet.
struct InkRegion:Equatable {
    let page:String
    let stamp:String
    let box:CGRect

    init?(page:InkPage,visionRect:CGRect) {
        let size=InkPage.size
        let box=CGRect(x:visionRect.minX*size.width,y:(1-visionRect.maxY)*size.height,
                       width:visionRect.width*size.width,height:visionRect.height*size.height)
            .integral.intersection(CGRect(origin:.zero,size:size))
        guard !page.removed,!box.isNull,!box.isEmpty else {return nil}
        self.page=page.id
        stamp=page.stamp
        self.box=box
    }

    init?(block:SectionBlock) {
        guard let input=block["inkSource"]?.object,let id=input["page"]?.string,let revision=input["stamp"]?.string,
              UUID(uuidString:id) != nil,UUID(uuidString:revision) != nil else {return nil}
        let bounds=CGRect(x:input["x"]?.integer ?? -1,y:input["y"]?.integer ?? -1,
                          width:input["width"]?.integer ?? 0,height:input["height"]?.integer ?? 0)
        guard bounds.width>0,bounds.height>0,CGRect(origin:.zero,size:InkPage.size).contains(bounds) else {return nil}
        page=id
        stamp=revision
        box=bounds
    }
    var position:PaperPosition {
        PaperPosition(fullPage:false,relativeZoom:min(4,max(1.1,InkPage.size.width/(box.width+60))),
                      center:CGPoint(x:box.midX,y:box.midY))
    }
    func matches(_ sheet:InkPage)->Bool { !sheet.removed && sheet.id==page && sheet.stamp==stamp }

    func paragraph(_ text:String)->SectionBlock {
        let source:SectionBlock=["page":.string(page),"stamp":.string(stamp),
            "x":.int(Int(box.minX)),"y":.int(Int(box.minY)),"width":.int(Int(box.width)),"height":.int(Int(box.height))]
        return SectionBlock.block("text",text:text).setting("inkSource",.object(source))
    }
}

struct InkWord:Identifiable {
    let id=newID()
    let source:InkRegion
    let language:String
    let text:String
    let confidence:Float
    func matches(_ query:String,pages:[InkPage])->Bool {
        (query.isEmpty || text.localizedStandardContains(query)) && pages.contains(where:source.matches)
    }
}

actor PrivateReader {
    enum Problem:Error {case language,unavailable}
    private func request()->VNRecognizeTextRequest {
        let request=VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.usesLanguageCorrection=true
        return request
    }
    func languages()throws->[String] {try request().supportedRecognitionLanguages()}
    func recognize(_ page:InkPage,language:String) throws -> [InkWord] {
        guard !page.removed else {return []}
        let scan=request()
        guard try scan.supportedRecognitionLanguages().contains(language) else {throw Problem.language}
        try Task.checkCancellation()
        guard let drawing=try page.render(scale:2,guides:false).cgImage else {throw Problem.unavailable}
        return try read(drawing,on:page,language:language,scan:scan)
    }
    func read(_ drawing:CGImage,on page:InkPage,language:String,scan provided:VNRecognizeTextRequest?=nil) throws -> [InkWord] {
        let scan=provided ?? request()
        scan.recognitionLanguages=[language]
        try VNImageRequestHandler(cgImage:drawing,options:[:]).perform([scan])
        try Task.checkCancellation()
        return (scan.results ?? []).compactMap { result in
            guard let best=result.topCandidates(1).first,
                  let source=InkRegion(page:page,visionRect:result.boundingBox) else {return nil}
            return InkWord(source:source,language:language,text:best.string,confidence:best.confidence)
        }
    }
}

struct InkSearch:View {
    let desk:Desk
    let note:String
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var phase
    @Environment(\.locale) private var locale
    @State private var reader=PrivateReader()
    @State private var languages=[String]()
    @State private var language=""
    @State private var scope=InkSearchPages.Scope.notebook
    @State private var query=""
    @State private var results=[InkSearchPages.Match]()
    @State private var proposed:InkSearchPages.Match?
    @State private var correction=""
    @State private var message:LocalizedStringKey?
    @State private var running:Task<Void,Never>?
    @State private var scanned=false
    @State private var checked=0
    @State private var limit=40
    @State private var expired=false
    @State private var failed=false

    private var deadline:Int64? {
        [desk.session?.expiresAt,desk.account?.offlineUntil].compactMap{$0}.min()
    }
    private var eligible:Bool {
        phase == .active && !expired && desk.canReadHandwriting && desk.book.selected==note
    }
    private var directory:InkSearchPages {InkSearchPages(desk.book,from:note,scope:scope)}

    var body:some View {
        let available=directory
        NavigationStack {
            List {
                if eligible {
                    choices(available)
                    if let message {Text(message)}
                    if scanned || !results.isEmpty {readings(available)}
                } else {
                    Text("Reconnect to renew access before searching this workspace.")
                }
            }
            .navigationTitle("Find handwriting").navigationBarTitleDisplayMode(.inline)
            .toolbar {Button("Done"){reset();dismiss()}}
            .task {
                do {
                    languages=try await reader.languages()
                    language=languages.first(where:{$0.hasPrefix(locale.language.languageCode?.identifier ?? "en")}) ?? languages.first ?? ""
                } catch {languages=[]}
                if languages.isEmpty {message="Recognition is unavailable here. You can still read and edit the original."}
            }
            .task(id:deadline) {
                expired=false
                guard let deadline else {return}
                let delay=deadline.asDate.timeIntervalSinceNow
                if delay>0 {do {try await Task.sleep(for:.seconds(delay))}catch{return}}
                guard !Task.isCancelled else {return}
                expired=true
                reset()
            }
            .onChange(of:eligible) {if !eligible {reset()}}
            .onChange(of:available.version) {
                let changed=running != nil || scanned
                reset()
                if available.project==nil {scope = .notebook}
                if changed {message="The notebook changed. Read the current pages again."}
            }
            .onDisappear {reset()}
            .sheet(item:$proposed,onDismiss:{correction="";failed=false}) { match in review(match) }
            .accessibilityHidden(phase != .active || desk.locked)
            .overlay {if phase != .active || desk.locked {PrivacyCover()}}
        }
    }

    private func choices(_ available:InkSearchPages)->some View {
        Section {
            if let project=available.project {
                Picker("Look in",selection:$scope) {
                    Text("This notebook").tag(InkSearchPages.Scope.notebook)
                    Text("This project").tag(InkSearchPages.Scope.project)
                }.pickerStyle(.segmented).accessibilityIdentifier("handwriting.scope")
                    .onChange(of:scope) {reset()}
                if scope == .project {
                    Text(verbatim:project).font(.headline)
                    Text("Includes downloaded notebooks and your local changes in this project.")
                        .font(.footnote).foregroundStyle(.secondary)
                }
            }
            if languages.isEmpty && message==nil {Text("Checking on-device languages…").foregroundStyle(.secondary)}
            else if !languages.isEmpty {
                Picker("Writing language",selection:$language) {
                    ForEach(languages,id:\.self) { code in
                        Text(locale.localizedString(forIdentifier:code) ?? code).tag(code)
                    }
                }.disabled(running != nil).onChange(of:language) {reset()}
            }
            if running != nil {
                let count=available.sheets.count
                ProgressView("Reading page \(min(checked+1,count)) of \(count)",value:Double(checked),total:Double(max(1,count)))
                Button("Stop and discard",role:.cancel) {reset()}
            } else if !scanned {
                if available.sheets.isEmpty {Text("No saved handwriting here.")}
                Button("Read handwriting on this device",systemImage:"text.viewfinder") {start(available)}
                    .disabled(language.isEmpty || available.sheets.isEmpty)
            } else {
                Button("Discard readings",role:.destructive) {reset()}
            }
        } footer: {
            Text("Recognition runs on this device and can miss words or equations. Closing clears readings. Only text you insert and its page location can sync.")
        }
    }

    private func readings(_ available:InkSearchPages)->some View {
        let matches=results.lazy.filter {match in
            match.line.language==language && available.sheet(for:match) != nil &&
                (query.isEmpty || match.line.text.localizedStandardContains(query))
        }.prefix(limit+1)
        let rows=Array(matches)
        return Section("Proposed text") {
            TextField("Find a word",text:$query).textInputAutocapitalization(.never).autocorrectionDisabled()
                .submitLabel(.search).onChange(of:query) {limit=40}
            if rows.isEmpty && scanned {Text("No matching lines. Your writing is still on the page.").foregroundStyle(.secondary)}
            ForEach(rows.prefix(limit)) { match in
                if let sheet=available.sheet(for:match) {
                    Button {
                        guard eligible,directory.sheet(for:match) != nil else {return}
                        correction=match.line.text
                        proposed=match
                    } label: {
                        VStack(alignment:.leading,spacing:4) {
                            Text(verbatim:match.line.text).foregroundStyle(.primary)
                            if scope == .project {name(sheet).font(.subheadline)}
                            Text("Page \(sheet.number)").font(.caption).foregroundStyle(.secondary)
                            if match.line.confidence<0.8 {Label("Check this reading",systemImage:"questionmark.circle").font(.caption)}
                        }
                    }.accessibilityIdentifier("handwriting.reading")
                }
            }
            if rows.count>limit {Button("More results"){limit+=40}}
        }
    }
    @ViewBuilder private func name(_ sheet:InkSearchPages.Sheet)->some View {
        if sheet.title.isEmpty {Text("Untitled note")} else {Text(verbatim:sheet.title)}
    }

    private func review(_ match:InkSearchPages.Match)->some View {
        NavigationStack {
            Form {
                if eligible,let sheet=directory.sheet(for:match) {
                    Section("Original ink") {
                        if scope == .project {name(sheet).font(.headline)}
                        Text("Page \(sheet.number)")
                        InkExcerpt(page:sheet.page,area:match.line.source.box)
                        Button("Return to this line",systemImage:"pencil.tip") {visit(match)}.disabled(!desk.stored)
                    }
                    Section("Check the text before using it") {
                        TextField("Suggested text",text:$correction,axis:.vertical).lineLimit(2...10)
                            .accessibilityIdentifier("handwriting.correction")
                        if sheet.id.note != note {Text("The paragraph goes in the notebook shown above.")}
                        Button("Insert linked paragraph",systemImage:"text.badge.plus") {visit(match,insert:correction)}
                            .disabled(!canUse || !desk.stored)
                        Button("Copy corrected text",systemImage:"doc.on.doc") {
                            guard eligible,canUse,directory.sheet(for:match) != nil else {return}
                            UIPasteboard.general.setItems([[UTType.plainText.identifier:correction]],
                                options:[.localOnly:true,.expirationDate:Date().addingTimeInterval(120)])
                            proposed=nil
                            message="Copied on this device for two minutes."
                        }.disabled(!canUse)
                        Button("Discard this suggestion",role:.destructive) {
                            results.removeAll{$0.id==match.id}
                            proposed=nil
                        }
                        if failed {Text("Couldn’t open this page or save your change. Check the notebook and device storage.")}
                    }
                } else {Text("This page has changed. Read the current page again.")}
            }
            .navigationTitle("Compare with ink").navigationBarTitleDisplayMode(.inline)
            .toolbar {Button("Cancel") {proposed=nil}}
            .accessibilityHidden(!eligible)
            .overlay {if !eligible {PrivacyCover()}}
        }
    }

    private func visit(_ match:InkSearchPages.Match,insert text:String?=nil) {
        guard eligible,desk.openReading(match,from:note,scope:scope,insert:text) else {failed=true;return}
        reset()
        dismiss()
    }
    private var canUse:Bool { !correction.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty && correction.utf16.count<=16000 }
    private func reset() {
        running?.cancel()
        running=nil
        query=""
        results=[]
        checked=0
        limit=40
        proposed=nil
        correction=""
        scanned=false
        failed=false
        message=nil
    }
    private func start(_ snapshot:InkSearchPages) {
        guard eligible,scope == .notebook || snapshot.project != nil else {return}
        reset()
        let version=snapshot.version
        let code=language
        running=Task {
            var failures=0
            for sheet in snapshot.sheets {
                guard !Task.isCancelled,eligible else {return}
                do {
                    let words=try await reader.recognize(sheet.page,language:code)
                    guard !Task.isCancelled,eligible,version==directory.version else {return}
                    results.append(contentsOf:words.map{InkSearchPages.Match(key:sheet.id,line:$0)})
                } catch {failures+=1}
                if Task.isCancelled {return}
                checked+=1
            }
            if failures>0 {message="Couldn’t read \(failures) of \(snapshot.sheets.count) pages. The ink is unchanged."}
            running=nil
            scanned=true
        }
    }
}

private struct InkExcerpt:View {
    let page:InkPage
    let area:CGRect
    @State private var excerpt:UIImage?
    var body:some View {
        Group {
            if let excerpt {
                Image(uiImage:excerpt).resizable().scaledToFit().accessibilityLabel("Highlighted handwriting")
            } else {Text("Open the original to compare.") }
        }
        .task(id:page.stamp) {
            let rect=area.insetBy(dx:-24,dy:-48).intersection(CGRect(origin:.zero,size:InkPage.size))
            guard let original=try? page.render(scale:2) else {return}
            excerpt=UIGraphicsImageRenderer(size:rect.size).image {context in
                original.draw(at:CGPoint(x:-rect.minX,y:-rect.minY))
                context.cgContext.setFillColor(UIColor.systemYellow.withAlphaComponent(0.3).cgColor)
                context.cgContext.fill(area.offsetBy(dx:-rect.minX,dy:-rect.minY))
            }
        }
    }
}
