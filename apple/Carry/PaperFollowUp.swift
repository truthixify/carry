import Foundation

extension PaperShelf {
    // A sheet may arrive out of order, but a missing or mixed page must never
    // turn a partial list into a successful submission or a printable plan.
    func edition(_ batch:String,space:String)->[PrintPage]? {
        let group=pages.filter{$0.batch==batch}.sorted{$0.number<$1.number}
        guard let first=group.first,first.total==group.count,first.space==space,
              Calendar.civil.fromDay(first.day) != nil,Set(group.map(\.id)).count==group.count,
              group.enumerated().allSatisfy({offset,p in
                  p.valid && p.number==offset+1 && p.space==space && p.day==first.day &&
                  p.total==first.total && p.edition==first.edition && p.at==first.at
              }) else {return nil}
        let keys=group.flatMap{$0.rows.map(\.task)}
        guard keys.count<=1000,Set(keys).count==keys.count else {return nil}
        return group
    }

    func registered(_ call:PaperCall)->Bool {
        guard call.command.kind=="issue",let key=call.command["batch"]?.string,
              let known=edition(key,space:call.space),known.first?.day==call.command["day"]?.string,
              let ids=call.command["tasks"]?.array else {return false}
        return known.flatMap{$0.rows.map(\.task)}.map(Value.string)==ids
    }
}

struct PaperFollowUp {
    enum Origin:Equatable {
        case open,changed,additional,handwritten,project
    }
    struct Line:Identifiable {
        let task:ProjectTask
        let origin:Origin
        var id:String {task.id}
    }
    let owner,space,cursor:String
    let previous:String?
    let zone:TimeZone
    let day:Date
    let lines:[Line]
    let scan:String?
    let scanVersion:Int?

    init?(_ b:Notebook,space:String,after id:String?=nil,now:Date=Date()) {
        guard let account=b.account,b.paperAvailable(space,now:now) else {return nil}
        let shelf=b.paperShelf
        let source=id.flatMap{key in shelf.scans.first{$0.id==key && $0.space==space}}
        guard id==nil || source != nil else {return nil}
        var printed=[String:PrintRow]()
        var prior:String?
        if let page=source?.page {
            guard let issued=shelf.pages.first(where:{$0.id==page && $0.space==space}),
                  let group=shelf.edition(issued.batch,space:space) else {return nil}
            prior=issued.day
            for row in group.flatMap(\.rows) {printed[row.task]=row}
        }
        let added=Set(source?.added.map(\.task) ?? [])
        let calendar=Calendar.agenda(AgendaSelection(b).zone)
        let today=calendar.dayKey(now)
        let base=max(prior ?? today,today)
        guard let dayKey=source==nil ? today:calendar.move(base,by:1),
              let suggested=calendar.fromDay(dayKey) else {return nil}
        day=suggested;zone=calendar.timeZone;previous=prior
        self.space=space;owner=account.owner;cursor=account.cursor
        scan=id;scanVersion=source?.version
        lines=b.paperTasks(space).map{task in
            let origin:Origin
            if added.contains(task.id) {origin = .handwritten}
            else if let was=printed[task.id] {
                origin=was.title==task.title && was.due==task.due && was.note==task.note ? .open:.changed
            } else {origin=prior==nil ? .project:.additional}
            return Line(task:task,origin:origin)
        }
    }

    func current(_ b:Notebook,now:Date=Date())->Bool {
        guard b.account?.owner==owner,b.account?.cursor==cursor,b.paperAvailable(space,now:now),
              AgendaSelection(b).zone==zone else {return false}
        if let scan {
            return b.paperShelf.scans.contains{$0.space==space && $0.id==scan && $0.version==scanVersion}
        }
        return true
    }

    func issue(in b:Notebook,day:Date,excluding:Set<String>,now:Date=Date())throws->SectionBlock {
        let chosen=lines.map(\.id).filter{!excluding.contains($0)}
        let key=Calendar.agenda(zone).dayKey(day)
        guard current(b,now:now),b.canPrintTasks(space),Calendar.civil.fromDay(key) != nil,
              (1...1000).contains(chosen.count) else {throw CarryIssue.unconfirmed}
        return ["kind":.string("issue"),"day":.string(key),"batch":.string(newID()),
                "cursor":.string(cursor),"tasks":.strings(chosen)]
    }
}

extension Notebook {
    func canPrintTasks(_ space:String)->Bool {
        agenda.queue.isEmpty && !paperQueue.contains{$0.call.space==space && $0.call.command.kind != "issue"}
    }
}
