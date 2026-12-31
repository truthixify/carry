import Foundation

struct PersonalInventory:Decodable {
    struct Includes:Decodable {let history,audio,inbox:Bool}
    struct Unfiled:Decodable {let items,originals,recordings:Int}
    struct Counts:Decodable {
        let notes,versions,annotations,citations,pages,originals,recordings,calendar,focus,tools:Int
        let voice,practice,lecture,decisions,sheets,scans:Int
        let latestNote:Int64?

        func consistent(with selection:PersonalSelection)->Bool {
            let numbers=[notes,versions,annotations,citations,pages,originals,recordings,calendar,focus,tools,
                         voice,practice,lecture,decisions,sheets,scans]
            guard numbers.allSatisfy({(0...32*1024*1024).contains($0)}),
                  versions>=notes,selection.history || versions==notes,
                  (latestNote != nil)==(notes>0),(latestNote ?? 0)>=0,
                  voice<=recordings,recordings<=originals+voice,selection.audio || recordings==0 else {return false}
            return true
        }
    }
    struct Project:Decodable,Identifiable {
        let id:String
        let counts:Counts
    }
    let revision:Int
    let includes:Includes
    let projects:[Project]
    let unfiled:Unfiled

    func matches(_ copy:PersonalCopy,selection:PersonalSelection,order:[String],revision:Int)->Bool {
        guard self.revision==revision,projects.map(\.id)==order,Set(order)==selection.projects,
              order.count==selection.projects.count,projects.count==copy.projects,
              includes.history==selection.history,includes.audio==selection.audio,includes.inbox==selection.inbox,
              (0...32*1024*1024).contains(unfiled.items),(0...unfiled.items).contains(unfiled.originals),
              (0...unfiled.originals).contains(unfiled.recordings),selection.inbox || unfiled.items==0,
              selection.audio || unfiled.recordings==0,
              projects.allSatisfy({$0.counts.consistent(with:selection)}) else {return false}
        func sum(_ key:KeyPath<Counts,Int>)->Int {projects.reduce(0){$0+$1.counts[keyPath:key]}}
        return sum(\.notes)==copy.notes && sum(\.versions)==copy.versions &&
            sum(\.pages)==copy.pages && sum(\.tools)==copy.tools &&
            sum(\.originals)+unfiled.originals==copy.originals &&
            sum(\.recordings)+unfiled.recordings==copy.recordings
    }
}
