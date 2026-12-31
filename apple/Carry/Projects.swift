import Foundation

typealias SectionBlock = [String:Value]
extension Value {
    var string: String? { if case let .string(v) = self { return v }; return nil }
    var array: [Value] { if case let .list(v) = self { return v }; return [] }
    var object: SectionBlock { if case let .object(v) = self { return v }; return [:] }
    var integer: Int { if case let .number(v) = self { return NSDecimalNumber(decimal:v).intValue }; return 0 }
    static func int(_ v:Int) -> Value { .number(Decimal(v)) }
    static func strings(_ list:[String]) -> Value { .list(list.map(Value.string)) }
}
extension Dictionary where Key == String, Value == Carry.Value {
    var key: String { self["id"]?.string ?? "" }
    var kind: String { self["kind"]?.string ?? "" }
    var bodyText: String { self["text"]?.string ?? "" }
    var supported: Bool { ["text","list","table","link","tag","annotation","sticker"].contains(kind) }
    var searchable: String {
        var fields = [bodyText, self["name"]?.string ?? "", self["excerpt"]?.string ?? ""]
        fields += self["items"]?.array.compactMap(\.string) ?? []
        for row in self["rows"]?.array ?? [] { fields += row.array.compactMap(\.string) }
        return fields.filter { !$0.isEmpty }.joined(separator:" ")
    }
    static func block(_ name:String, text:String? = nil) -> Self {
        var result:Self = ["id":.string(newID()),"kind":.string(name)]
        if let text { result["text"] = .string(text) }
        return result
    }
    func setting(_ key:String, _ value:Carry.Value?) -> Self {
        var copy = self
        copy[key] = value
        return copy
    }
    func replacing(_ text:String) -> Self {
        var copy = setting("text",.string(text))
        if let marks = self["marks"]?.array {
            copy["marks"] = .list(marks.compactMap { value in
                var mark = value.object
                guard let r = shiftedRange(bodyText,text,mark) else { return nil }
                mark["start"] = .int(r.location)
                mark["end"] = .int(NSMaxRange(r))
                return .object(mark)
            })
        }
        return copy
    }
}

struct ProjectFolder: Codable, Identifiable {
    var id = newID()
    var title = ""
}
struct ProjectTask: Codable, Identifiable {
    var id = newID()
    var title = ""
    var done = false
    var due, note:String?
    var source:SourceSpot?
    var ink:LectureValue.Region?
    var fields:SectionBlock {
        var result:SectionBlock = ["id":.string(id),"title":.string(title),"done":.bool(done)]
        if let due { result["due"] = .string(due) }
        if let note { result["note"] = .string(note) }
        if let source {result["source"] = .object(source.fields)}
        if let ink {result["ink"] = .object(ink.fields)}
        return result
    }
}
struct Filing: Codable {
    var folder:String?
    var tags:[String] = []
    var pinned = false
    var `private` = false
}
struct Organization: Codable {
    var goal = ""
    var priority = "normal"
    var due:String?
    var tags:[String] = []
    var pinned = false
    var folders:[ProjectFolder] = []
    var tasks:[ProjectTask] = []
    var items:[String:Filing] = [:]
}
struct ClosedItem: Codable, Identifiable {
    let space, title, state:String
    var note:String?
    let at:Int64
    var recoverUntil:Int64?
    let count:Int
    var id:String { note ?? space }
}
struct ActivityEvent: Codable, Identifiable {
    let id,space,label,by:String
    let at:Int64
    var note:String?
    var revision:Int?
    var decision:String?
    var calendar:String?
    var calendarVersion:Int?
    var calendarIndex:Int?
}
struct ProjectLibrary: Codable {
    var inkTasks:Bool?
    var mergeHistory:Bool?
    var profile:SavedRegion?
    var tools:[ToolEnvelope]?
    var paper:PaperShelf?
    var practice:[PracticeCard]?
    var lectures:[LectureMarker]?
    var memory:MemoryCatalog?
    var voice:[VoiceIndex]?
    var speech:SpeechAccess?
    var calendar:[AgendaSeries]?
    var focus:[FocusRecord]?
    var packs:[PackStatus]?
    var alerts:AlertBox?
    var schedule:PreparationPolicy?
    var captures:[CaptureMeta]?
    var checkpoints:[SavedPlace]?
    var pendingInvitations:Int?
    var files:[FileInfo]?
    var claims:[Claim]?
    var box,boxOptions:[BoxSource]?
    var boxInspection,boxVerification:Bool?
    var decisions:[Decision]?
    let closed:[ClosedItem]
    var activity:[ActivityEvent]
}
struct ProjectInventory: Decodable {
    struct Item: Decodable,Identifiable {
        let id,title:String
        let revision:Int
        let excluded,trashed:Bool
    }
    let space,title,state,purpose,cursor,proof:String
    var note,destination,destinationTitle:String?
    let items:[Item]
    let pages,files,tasks,reviews,pending,external,excluded:Int
}
extension Space {
    var details:Organization { organization ?? Organization() }
    func display(in spaces:[Space]) -> String {
        spaces.contains { $0.id != id && $0.title == title } ? title + " · " + id.prefix(6) : title
    }
}
extension Account {
    func projectNotes(_ space:Space, query:String) -> [Note] {
        let terms = query.split(whereSeparator:\.isWhitespace)
        let details = space.details
        return notes.filter { note in
            guard note.space == space.id else { return false }
            let item = details.items[note.id] ?? Filing()
            let folder = details.folders.first(where:{$0.id==item.folder})?.title ?? ""
            let text = [space.title,details.goal,folder,note.title] + details.tags + item.tags + note.blocks.map(\.searchable)
            let joined = text.joined(separator:" ")
            return terms.allSatisfy { joined.localizedCaseInsensitiveContains(String($0)) }
        }.sorted { a,b in
            let left = details.items[a.id]?.pinned ?? false, right = details.items[b.id]?.pinned ?? false
            return left != right ? left : a.updatedAt > b.updatedAt
        }
    }
}
extension String {
    var projectTags:[String] {
        var seen:Set<String> = []
        return split(separator:",").map { $0.trimmingCharacters(in:.whitespacesAndNewlines) }
            .filter { !$0.isEmpty && seen.insert($0.lowercased()).inserted }
    }
}
