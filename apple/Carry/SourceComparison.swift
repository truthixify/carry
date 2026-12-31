import Foundation

/// A comparison holds only the two authorized reads. Neither revision is
/// written back, cached in the note, nor used as a replacement for the other.
struct SourceComparison {
    struct Side {
        let text,location:String
        let spot:SourceSpot?
        var column:Int?
    }
    struct Change {
        let label:String
        let previous,current:Side?
    }
    enum Problem:Error {
        case access,unsupported,ambiguous,missing
        var message:String {
            switch self {
            case .access:return String(localized:"Refresh files to check access and both revisions.")
            case .unsupported:return String(localized:"These revisions have different formats or no comparable text. Open each original to check it.")
            case .ambiguous:return String(localized:"Choose a column with a different, nonempty value for each row in both revisions.")
            case .missing:return String(localized:"The table headings or row locations are incomplete or repeated. Check both originals.")
            }
        }
    }
    let previous,current:FileViewData
    let headings:[String]?
    private let left,right:FileViewData.Details
    private let oldColumns,newColumns:[String:Int]

    init(_ older:FileViewData,_ latest:FileViewData,target:EvidenceFile,revision:String,digest:String?=nil,account:Account?)throws {
        let first=older.meta,second=latest.meta
        guard target.accepts(second,account:account),first.file==second.file,first.space==second.space,
              first.revision==revision,first.revision != second.revision,first.provider==second.provider,
              digest==nil || first.digest==digest,
              [older,latest].allSatisfy({input in
                  input.versions.first==second && input.versions.contains(first) &&
                  input.versions.allSatisfy{$0.file==second.file && $0.space==second.space && $0.provider==second.provider} &&
                  Set(input.versions.map(\.revision)).count==input.versions.count
              }) else {throw Problem.access}
        guard let a=older.details,let b=latest.details,first.kind==second.kind,first.readableBrief else {throw Problem.unsupported}
        previous=older;current=latest;left=a;right=b
        if first.kind=="csv" {
            func columns(_ details:FileViewData.Details)throws->[String:Int] {
                guard let headers=details.headers,!headers.isEmpty,headers.count<=80,Set(headers).count==headers.count,
                      let rows=details.rows,rows.count==details.locations.count,rows.count<=2500,
                      rows.count*headers.count<=70000,rows.allSatisfy({$0.count==headers.count}) else {throw Problem.missing}
                for (index,row) in rows.enumerated() {
                    let location=details.locations[index]
                    guard location.row==index+2,location.text.utf8.elementsEqual(row.joined(separator:" · ").utf8)
                    else {throw Problem.missing}
                }
                return Dictionary(uniqueKeysWithValues:headers.enumerated().map{($1,$0)})
            }
            let lhs=try columns(a),rhs=try columns(b)
            let shared=(a.headers ?? []).filter{rhs[$0] != nil}
            guard !shared.isEmpty else {throw Problem.missing}
            headings=shared;oldColumns=lhs;newColumns=rhs
        } else {
            guard !a.locations.isEmpty || !b.locations.isEmpty else {throw Problem.unsupported}
            headings=nil;oldColumns=[:];newColumns=[:]
        }
    }

    func changes(key:String?)throws->[Change] {
        if headings == nil {return try lines()}
        guard let key,let first=oldColumns[key],let second=newColumns[key],
              let old=left.rows,let new=right.rows else {throw Problem.ambiguous}
        func index(_ rows:[[String]],_ column:Int)throws->[String:Int] {
            var result=[String:Int]()
            for (i,row) in rows.enumerated() {
                let value=row[column]
                guard !value.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty,result[value]==nil else {throw Problem.ambiguous}
                result[value]=i
            }
            return result
        }
        let a=try index(old,first),b=try index(new,second)
        let columns=(left.headers ?? [])+(right.headers ?? []).filter{oldColumns[$0]==nil}
        var result=[Change]()
        for (i,row) in old.enumerated() {
            let name=row[first]
            guard let j=b[name] else {
                result.append(Change(label:name,previous:side(previous,i),current:nil))
                continue
            }
            let lhs=offsets(row),rhs=offsets(new[j])
            for column in columns where column != key {
                let x=oldColumns[column],y=newColumns[column]
                if let x,let y,row[x].utf8.elementsEqual(new[j][y].utf8) {continue}
                result.append(Change(label:name+" · "+column,
                    previous:x.map{side(previous,i,column:$0,value:row[$0],start:lhs[$0])},
                    current:y.map{side(current,j,column:$0,value:new[j][$0],start:rhs[$0])}))
            }
        }
        for (j,row) in new.enumerated() where a[row[second]]==nil {
            result.append(Change(label:row[second],previous:nil,current:side(current,j)))
        }
        return result
    }

    func cell(_ side:Side,key:String)->EvidenceCell? {
        guard let spot=side.spot,let index=side.column,let k=newColumns[key],
              let headers=right.headers,let rows=right.rows,
              spot.file==current.meta.file,spot.revision==current.meta.revision,
              rows.indices.contains(spot.part),rows[spot.part].indices.contains(index),
              rows[spot.part][index].utf8.elementsEqual(side.text.utf8) else {return nil}
        return EvidenceCell(headers,rows:rows,key:k,row:spot.part,column:index,units:-1)
    }
    private func offsets(_ row:[String])->[Int] {
        var next=0
        return row.map{value in
            defer {next+=value.utf16.count+" · ".utf16.count}
            return next
        }
    }
    private func lines()throws->[Change] {
        func positions(_ data:FileViewData.Details)throws->[Int:Int] {
            var result=[Int:Int]()
            for (i,entry) in data.locations.enumerated() {
                guard let number=current.meta.kind=="pdf" ? entry.page:entry.line,
                      number>0,result[number]==nil else {throw Problem.missing}
                result[number]=i
            }
            return result
        }
        let a=try positions(left),b=try positions(right)
        var result=[Change]()
        for number in Set(a.keys).union(b.keys).sorted() {
            let x=a[number],y=b[number]
            if let x,let y,left.locations[x].text.utf8.elementsEqual(right.locations[y].text.utf8),
               left.locations[x].heading==right.locations[y].heading {continue}
            let before=x.map{side(previous,$0)},after=y.map{side(current,$0)}
            let label=y.map{right.locations[$0].label} ?? before?.location ?? ""
            result.append(Change(label:label,previous:before,current:after))
        }
        return result
    }
    // A date may be the only edit. Offer the precise old selection only
    // when its entire line or page is identical at the same location.
    // Never search for similar words or infer a row match in a table.
    func matchingRequirement(_ old:SourceSpot)->(SourceSpot,String)? {
        guard headings==nil,old.file==previous.meta.file,old.revision==previous.meta.revision,
              left.locations.indices.contains(old.part),right.locations.indices.contains(old.part),
              old.start>=0,old.end>old.start,old.end-old.start<=16000 else {return nil}
        let a=left.locations[old.part],b=right.locations[old.part]
        guard a.line==b.line,a.page==b.page,a.row==b.row,a.heading==b.heading,
              a.text.utf8.elementsEqual(b.text.utf8),old.end<=a.text.utf16.count,
              let range=Range(NSRange(location:old.start,length:old.end-old.start),in:a.text) else {return nil}
        let quote=String(a.text[range])
        guard !quote.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty else {return nil}
        return (SourceSpot(file:old.file,revision:current.meta.revision,part:old.part,start:old.start,end:old.end),quote)
    }
    private func side(_ data:FileViewData,_ part:Int,column:Int?=nil,value:String?=nil,start:Int=0)->Side {
        let row=data.meta.revision==previous.meta.revision ? left.locations[part]:right.locations[part]
        let text=value ?? row.text
        let place=[row.label,row.heading,column.map{String(localized:"Column \($0+1)")}].compactMap{$0}.joined(separator:" · ")
        let length=text.utf16.count
        let spot=(1...16000).contains(length) ?
            SourceSpot(file:data.meta.file,revision:data.meta.revision,part:part,start:start,end:start+length):nil
        return Side(text:text,location:place,spot:spot,column:column)
    }
}

// The two authorized reads stay in the comparison screen. A changed line
// is a candidate for human review, never an automatic task replacement.
struct TaskPassageChange:Identifiable {
    let file:EvidenceFile
    let job:String
    let version:Int
    let cursor:String
    let task:ProjectTask
    let previous,source:SourceSpot
    let before,after:String
    var proposedDay:String?
    var id:String {task.id}

    private static func request(_ session:String?,target:EvidenceFile,in account:Account)->Preparation? {
        guard let session,account.identity=="workos",target.meta.provider=="box",
              target.accepts(target.meta,account:account),let policy=account.library?.schedule,policy.taskRevision==true,
              let job=policy.jobs.first(where:{$0.id==session}),job.followRevision==true,job.mode=="workspace",
              job.provider=="box",job.file==target.meta.file,job.space==target.meta.space,job.plan != nil,
              job.revision==target.meta.revision,job.previousRevision != nil,
              job.state=="review" || job.state=="finished" && job.choice=="keep" else {return nil}
        return job
    }

    static func matchingTasks(in pair:SourceComparison,changes:[SourceComparison.Change],session:String?,
                              target:EvidenceFile,account:Account?)->[Self] {
        guard let account,let job=request(session,target:target,in:account),job.task==nil,
              account.library?.schedule?.deadlineRevision==true,account.library?.schedule?.taskLink==true,
              pair.current.meta==target.meta,pair.previous.meta.revision==job.previousRevision,
              let plan=job.plan,let day=plan.deadline,plan.source.file==job.file,plan.source.revision==job.revision,
              changes.contains(where:{$0.current?.spot?.part==plan.source.part}),
              let project=account.spaces.first(where:{$0.id==job.space}) else {return []}
        return project.details.tasks.compactMap {task in
            guard !task.done,let due=task.due,due != day,let old=task.source,
                  let (spot,quote)=pair.matchingRequirement(old) else {return nil}
            return Self(file:target,job:job.id,version:job.version,cursor:account.cursor,task:task,
                        previous:old,source:spot,before:quote,after:quote,proposedDay:day)
        }
    }

    static func choices(for change:SourceComparison.Change,session:String?,target:EvidenceFile,in account:Account?)->[Self] {
        guard let account,let job=request(session,target:target,in:account),
              let project=account.spaces.first(where:{$0.id==job.space}),
              let left=change.previous,let previous=left.spot,let right=change.current,let source=right.spot,
              previous.file==job.file,previous.revision==job.previousRevision,
              source.file==job.file,source.revision==target.meta.revision,source.revision==job.revision,
              !right.text.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty else {return []}
        return project.details.tasks.compactMap {task in
            guard !task.done,let old=task.source,old.file==previous.file,old.revision==previous.revision,
                  old.part==previous.part,old.start<previous.end,previous.start<old.end else {return nil}
            return Self(file:target,job:job.id,version:job.version,cursor:account.cursor,task:task,
                        previous:old,source:source,before:left.text,after:right.text)
        }
    }

    func current(in account:Account?)->Bool {
        guard let account,account.cursor==cursor,account.identity=="workos",file.accepts(file.meta,account:account),
              let live=Self.request(job,target:file,in:account),live.version==version,
              live.previousRevision==previous.revision,live.revision==source.revision,
              let project=account.spaces.first(where:{$0.id==file.meta.space}) else {return false}
        if let proposedDay {
            guard live.plan?.deadline==proposedDay,live.task==nil,account.library?.schedule?.deadlineRevision==true,
                  account.library?.schedule?.taskLink==true else {return false}
        }
        return project.details.tasks.contains{$0.id==id && $0.fields==task.fields}
    }
    static func title(_ raw:String)->String? {
        let value=raw.trimmingCharacters(in:.whitespacesAndNewlines)
        return !value.isEmpty && value.utf16.count<=240 && value.rangeOfCharacter(from:.controlCharacters)==nil ? value:nil
    }
    func command(_ text:String)->SectionBlock? {
        guard let title=Self.title(text),proposedDay==nil || title.utf8.elementsEqual(task.title.utf8) else {return nil}
        return ["kind":.string("reviseTask"),"job":.string(job),"version":.int(version),
                "cursor":.string(cursor),"task":.string(id),"previous":.object(previous.fields),
                "source":.object(source.fields),"title":.string(title)]
    }
}
