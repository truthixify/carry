import PencilKit
import SwiftUI

struct InkPreset: Codable, Equatable, Hashable {
    var tool: InkTool
    var color: InkColor
    var width: CGFloat
    var name: String { "\(color.rawValue) \(tool.rawValue.lowercased()), \(width.formatted()) pt" }
    var valid: Bool { [.pen,.pencil,.marker].contains(tool) && (1...8).contains(width) }
}

enum PencilShortcut: String, Codable, CaseIterable {
    case eraser = "Swap eraser", favorite = "Next favorite", undo = "Undo", off = "Off"
}

struct PenPreferences: Codable, Equatable {
    var tool = InkTool.pen
    var color = InkColor.carbon
    var marker = InkColor.gold
    var width: CGFloat = 2.5
    var favorites = [InkPreset]()
    var tap = PencilShortcut.eraser
    var squeeze = PencilShortcut.off

    mutating func toggle(_ pen:InkPreset) {
        guard pen.valid else { return }
        if let index = favorites.firstIndex(of:pen) { favorites.remove(at:index) }
        else if favorites.count < 6 { favorites.append(pen) }
    }
}

struct PaperBookmark: Codable, Equatable, Identifiable {
    var id = newID()
    let page: String
    var name: String
    let position: PaperPosition
}

enum InkShape: String, CaseIterable {
    case line = "Line", rectangle = "Rectangle", oval = "Oval", triangle = "Triangle"

    // Preserve the ink, width and transform. Never recreate portions cut away by an eraser.
    func applying(to drawing: PKDrawing) -> PKDrawing? {
        guard let original = drawing.strokes.last, original.mask == nil,
              original.path.count >= 2, let first = original.path.first,
              let last = original.path.last else { return nil }
        let bounds = original.path.reduce(CGRect.null) { $0.union(CGRect(origin:$1.location,size:.zero)) }
        guard bounds.width + bounds.height >= 5 else { return nil }
        if self != .line && min(bounds.width,bounds.height) < 4 { return nil }
        let vertices: [CGPoint]
        switch self {
        case .line:
            guard hypot(first.location.x-last.location.x,first.location.y-last.location.y) >= 4 else { return nil }
            vertices = [first.location,last.location]
        case .rectangle:
            vertices = [bounds.origin,CGPoint(x:bounds.maxX,y:bounds.minY),
                        CGPoint(x:bounds.maxX,y:bounds.maxY),CGPoint(x:bounds.minX,y:bounds.maxY),bounds.origin]
        case .triangle:
            let top=CGPoint(x:bounds.midX,y:bounds.minY)
            vertices = [top,CGPoint(x:bounds.maxX,y:bounds.maxY),CGPoint(x:bounds.minX,y:bounds.maxY),top]
        case .oval:
            vertices = (0...72).map { n in
                let angle = CGFloat(n)*CGFloat.pi/36
                return CGPoint(x:bounds.midX+cos(angle)*bounds.width/2,y:bounds.midY+sin(angle)*bounds.height/2)
            }
        }
        let sample = original.path[original.path.count/2]
        // PencilKit interpolates control points. Repeat corners for a sharp join.
        let positions = self == .oval ? vertices : vertices.flatMap { [$0,$0,$0] }
        let points = positions.enumerated().map { index, position in
            PKStrokePoint(location:position,timeOffset:Double(index)*0.01,size:sample.size,
                          opacity:sample.opacity,force:sample.force,azimuth:sample.azimuth,altitude:sample.altitude)
        }
        let path = PKStrokePath(controlPoints:points,creationDate:original.path.creationDate)
        let updated = PKStroke(ink:original.ink,path:path,transform:original.transform,mask:nil)
        return PKDrawing(strokes:Array(drawing.strokes.dropLast()) + [updated])
    }
}

struct DrawingMenu: View {
    @Bindable var tools: InkTools
    let guiding:Bool
    let toggleGuide:()->Void
    var body: some View {
        Menu {
            Toggle(isOn:$tools.ruler) { Label("Ruler",systemImage:"ruler") }
            if guiding {
                Button("Return to previous view",systemImage:"minus.magnifyingglass",action:toggleGuide)
            } else {
                Button("Magnify writing area",systemImage:"plus.magnifyingglass",action:toggleGuide)
                    .keyboardShortcut("m",modifiers:[.command,.shift])
            }
            Menu("Refine last stroke",systemImage:"scribble.variable") {
                ForEach(InkShape.allCases,id:\.self) { shape in
                    Button(shape.rawValue) { tools.surface?.refine(shape) }
                }
            }.disabled(!tools.hasInk)
            Section("Favorite pens") {
                if tools.favorites.isEmpty {
                    Text("Tap the ink color to save a favorite.")
                }
                ForEach(tools.favorites,id:\.self) { favorite in
                    Button(favorite.name,systemImage:favorite.tool.symbol) { tools.choose(favorite) }
                }
            }
            Section("On supported Apple Pencils") {
                Picker("Double tap",selection:$tools.tap) { shortcuts }
                Picker("Squeeze",selection:$tools.squeeze) { shortcuts }
                Button("Swap eraser",systemImage:"eraser") { tools.perform(.eraser) }
                Button("Next favorite",systemImage:"star") { tools.perform(.favorite) }.disabled(tools.favorites.isEmpty)
            }
        } label: { Label("Drawing tools",systemImage:"pencil.and.ruler") }
    }
    private var shortcuts: some View {
        ForEach(PencilShortcut.allCases,id:\.self) { action in Text(action.rawValue).tag(action) }
    }
}

struct BookmarkList: View {
    let desk: Desk
    let tools: InkTools
    let note: String
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var phase
    @State private var name = ""
    private var marks: [PaperBookmark] {
        let visible = Set(desk.book.visiblePages.map(\.id))
        return (desk.book.bookmarks?[note] ?? []).filter { visible.contains($0.page) }
    }
    var body: some View {
        NavigationStack {
            List {
                Section("Bookmark this view on this device") {
                    TextField("Bookmark name",text:$name).onSubmit(save)
                    Button("Add bookmark",systemImage:"bookmark",action:save)
                        .disabled(trimmed.isEmpty || trimmed.count > 80 || !desk.stored)
                }
                Section("Saved places") {
                    if marks.isEmpty { Text("Zoom to a diagram or line to save its exact position.").foregroundStyle(.secondary) }
                    ForEach(marks) { mark in
                        Button {
                            if let page = desk.book.visiblePages.first(where:{$0.id == mark.page}) {
                                let same = desk.book.activePage?.id == mark.page
                                desk.showPage(page,position:mark.position)
                                if same { tools.surface?.jump(to:mark.position) }
                                dismiss()
                            }
                        } label: {
                            HStack {
                                Label(mark.name,systemImage:"bookmark.fill")
                                Spacer()
                                if let i=desk.book.visiblePages.firstIndex(where:{$0.id==mark.page}) {
                                    Text("Page \(i+1)").foregroundStyle(.secondary)
                                }
                            }
                        }
                    }.onDelete { indices in
                        let removed=Set(indices.map { marks[$0].id })
                        desk.setBookmarks(marks.filter { !removed.contains($0.id) },note:note)
                    }
                }
            }
            .navigationTitle("Bookmarks").navigationBarTitleDisplayMode(.inline)
            .toolbar { Button("Done") { dismiss() } }
            .overlay { if phase != .active || desk.locked { PrivacyCover() } }
        }
    }
    private var trimmed:String { name.trimmingCharacters(in:.whitespacesAndNewlines) }
    private func save() {
        guard !trimmed.isEmpty,trimmed.count<=80,let pos=tools.surface?.position,let page=desk.book.activePage else {return}
        desk.setBookmarks(marks+[PaperBookmark(page:page.id,name:trimmed,position:pos)],note:note)
        if desk.stored {name=""}
    }
}
