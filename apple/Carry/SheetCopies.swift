import SwiftUI
import UniformTypeIdentifiers

private struct ReadyPDF:Transferable {
    let data:Data
    static var transferRepresentation:some TransferRepresentation {
        DataRepresentation(exportedContentType:.pdf) { $0.data }.suggestedFileName("Handwritten pages.pdf")
    }
}
private struct ReadyImage:Transferable {
    let data:Data
    static var transferRepresentation:some TransferRepresentation {
        DataRepresentation(exportedContentType:.png) { $0.data }.suggestedFileName("Handwritten page.png")
    }
}

private struct ReadyInk:Transferable {
    let data:Data
    static var transferRepresentation:some TransferRepresentation {
        DataRepresentation(exportedContentType:.carryInk) { $0.data }.suggestedFileName("Handwritten pages.carryink")
    }
}

struct SheetCopies:View {
    private enum Format {
        case pdf,png,editable
        var type:UTType {
            switch self {
            case .pdf:return .pdf
            case .png:return .png
            case .editable:return .carryInk
            }
        }
        var filename:String {
            switch self {
            case .pdf:return "Handwritten pages.pdf"
            case .png:return "Handwritten page.png"
            case .editable:return "Handwritten pages.carryink"
            }
        }
    }
    private struct Prepared {
        let data,proof:Data
        let name="Handwritten pages "+UUID().uuidString.prefix(8).lowercased()+".carryink"
    }

    let desk:Desk
    let note:String
    let first:String
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var phase
    @State private var selected=Set<String>()
    @State private var guides=true
    @State private var overlays=true
    @State private var format=Format.pdf
    @State private var textOnCopy=false
    @AppStorage("CarryPrintPaper") private var printPaper=PrintPaper.original
    @State private var prepared:Prepared?
    @State private var saving=false
    @State private var status=""
    @State private var preparing:Task<Void,Never>?
    private var pages:[InkPage] {desk.book.visiblePages}
    private var image:Bool {format == .png}
    private var editable:Bool {format == .editable}
    private var allowed:Bool {!desk.locked && desk.session?.expired != true && desk.book.selected==note}
    private var picked:[InkPage] {pages.filter{selected.contains($0.id)}}
    private var version:[String] {pages.map{$0.id+$0.stamp}}
    var body:some View {
        NavigationStack {
            Group {
                if !allowed {PrivacyCover()}
                else if let prepared {preview(prepared)}
                else {selection}
            }
            .navigationTitle(prepared==nil ? "Export pages":"Preview copy").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                if prepared != nil { ToolbarItem(placement:.cancellationAction) {
                    Button("Change") { clear() }
                }}
                ToolbarItem(placement:.confirmationAction) {Button("Close") {dismiss()}}
            }
            .safeAreaInset(edge:.bottom) {
                if !status.isEmpty { Text(LocalizedStringKey(status)).font(.callout).padding().frame(maxWidth:.infinity).background(.thinMaterial) }
            }
            .accessibilityHidden(phase != .active || !allowed)
            .overlay {if phase != .active || !allowed { PrivacyCover() } }
            .onAppear { if selected.isEmpty {selected=[first]} }
            .onChange(of:version) { clear();selected.formIntersection(pages.map(\.id)) }
            .onChange(of:desk.book.sections) {clear()}
            .onChange(of:allowed) {_,authorized in if !authorized {clear();dismiss()}}
            .onChange(of:desk.book.owner) {clear();dismiss()}
            .onDisappear {preparing?.cancel()}
            .fileExporter(isPresented:$saving,document:prepared.map{SavedOriginal(data:$0.data)},contentType:format.type,
                          defaultFilename:editable ? prepared?.name:format.filename) { result in
                switch result {
                case .success: status="Copy saved to Files."
                case .failure: status="Copy was not saved. Choose another destination or try again."
                }
            }
        }
    }
    private var selection:some View {
        List {
            Section {
                Picker("Format",selection:$format) {
                    Text("PDF").tag(Format.pdf)
                    Text("PNG image").tag(Format.png)
                    Text("Editable").tag(Format.editable)
                }.pickerStyle(.segmented).onChange(of:format) {
                    if image {selected=[picked.first?.id ?? first]}
                }
                if format == .pdf {
                    Picker("Paper size",selection:$printPaper) {
                        ForEach(PrintPaper.allCases) { paper in Text(LocalizedStringKey(paper.rawValue)).tag(paper) }
                    }
                }
                Toggle("Show paper guides",isOn:$guides)
                if editable {Toggle("Include text boxes",isOn:$textOnCopy)}
                else {Toggle("Include text and photos on paper",isOn:$overlays)}
            } footer: {
                if editable {
                    Text("Anyone with this file can edit the strokes. Photos, page names, bookmarks, recognized words and the separate typed note stay out.")
                } else {
                    Text("Only the checked sheets are included. Bookmarks, search results, removed sheets and the separate typed note stay out.")
                }
            }
            Section {
                if !image {
                    Button(picked.count==pages.count ? "Clear selection":"Select all pages") {
                        selected=picked.count==pages.count ? []:Set(pages.map(\.id))
                    }
                }
                ForEach(Array(pages.enumerated()),id:\.element.id) { i,page in
                    Button {
                        if image {selected=[page.id]}
                        else if !selected.insert(page.id).inserted {selected.remove(page.id)}
                    } label: {
                        HStack {
                            PagePreview(page:page,sections:previewLabels,photos:editable ? [:]:desk.photos).frame(width:54)
                            Text(page.label.isEmpty ? "Page \(i+1)":page.label)
                            Spacer()
                            Image(systemName:selected.contains(page.id) ? "checkmark.circle.fill":"circle")
                        }
                    }.accessibilityValue(selected.contains(page.id) ? "Selected":"Not selected")
                }
            } header:{Text(image ? "Choose one page":"\(picked.count) selected")}
            if editable {
                Section("Carry ink") {
                    Text("Use Import & export in Paper and options to reopen the file. It contains original stroke details and is not encrypted. Choose PDF for a flattened copy.")
                }
            }
        }.disabled(preparing != nil)
        .safeAreaInset(edge:.bottom) {
            Group {
                if preparing != nil { Button("Cancel preview") {clear()} }
                else {Button("Preview copy",action:prepare).disabled(picked.isEmpty)}
            }.buttonStyle(.borderedProminent).padding().frame(maxWidth:.infinity).background(.bar)
        }
    }
    private var previewLabels:[SectionBlock] {
        if editable {return textOnCopy ? desk.book.sections.filter{$0.kind=="sticker"}:[]}
        return overlays ? desk.book.sections:[]
    }
    private func clear() {
        preparing?.cancel()
        preparing=nil
        prepared=nil
        status=""
    }
    private func prepare() {
        guard preparing==nil,allowed,!picked.isEmpty else {return}
        let owner=desk.book.owner,kind=format
        let copy=PaperExport(pages:picked,sections:previewLabels,photos:editable ? [:]:desk.photos,
                             guides:guides,overlays:editable ? textOnCopy:overlays,
                             printPaper:format == .pdf ? printPaper:.original)
        status=""
        preparing=Task {
            let rendering=Task.detached(priority:.userInitiated) {()throws ->Prepared in
                if kind == .editable {
                    let output=try EditableSheets(from:copy).bytes()
                    let restored=try EditableSheets.open(output)
                    return Prepared(data:output,proof:try restored.preview())
                }
                let output=try kind == .png ? copy.png():copy.document()
                return Prepared(data:output,proof:output)
            }
            do {
                let result=try await withTaskCancellationHandler {try await rendering.value} onCancel:{rendering.cancel()}
                guard !Task.isCancelled,allowed,desk.book.owner==owner else {return}
                prepared=result
            } catch {
                guard !Task.isCancelled else {return}
                status=(error as? SheetFileError)?.title ?? "Couldn’t prepare every sheet. Check the drawings and download any missing photos, or turn off text and photos."
            }
            preparing=nil
        }
    }
    private func preview(_ copy:Prepared)->some View {
        VStack {
            if image,let picture=UIImage(data:copy.proof) {
                ScrollView([.horizontal,.vertical]) {Image(uiImage:picture).resizable().frame(width:768,height:1024)}
            } else {ReadingPDF(bytes:copy.proof)}
            if editable {
                Text("Editable strokes · Carry ink").font(.footnote)
                Text(verbatim:copy.name).font(.caption).foregroundStyle(.secondary)
                    .accessibilityIdentifier("ink.filename")
            }
            HStack(spacing:26) {
                Button("Save to Files",systemImage:"folder") {saving=true}
                if image {
                    ShareLink(item:ReadyImage(data:copy.data),preview:SharePreview("Handwritten page.png"))
                } else {
                    if editable {
                        ShareLink(item:ReadyInk(data:copy.data),preview:SharePreview("Handwritten pages.carryink"))
                    } else {ShareLink(item:ReadyPDF(data:copy.data),preview:SharePreview("Handwritten pages.pdf"))}
                }
            }.buttonStyle(.bordered).padding()
        }
    }
}
