import XCTest
@testable import Carry

extension LastBarTests {
    private func survey(_ base:FileInfo,_ revision:String,provider:String="local",kind:String="csv")->FileInfo {
        FileInfo(file:base.file,space:base.space,name:"Survey",revision:revision,mime:"text/plain",
            digest:Data(revision.utf8).sha256,provider:provider,kind:kind,searchable:"All rows",
            bytes:3,capturedAt:100,preview:false)
    }
    private func table(_ versions:[FileInfo],_ index:Int,headers:[String],rows:[[String]])->FileViewData {
        let locations=rows.enumerated().map{index,row in
            FileViewData.Location(label:"Row \(index+2)",text:row.joined(separator:" · "),line:index+2,row:index+2)
        }
        return FileViewData(meta:versions[index],versions:versions,
            details:FileViewData.Details(locations:locations,headers:headers,rows:rows))
    }
    private func compare(_ a:FileViewData,_ b:FileViewData)throws->SourceComparison {
        let account=notebook([b.meta]).account
        let target=try XCTUnwrap(EvidenceFile(b.meta,space:space,in:account))
        return try SourceComparison(a,b,target:target,revision:a.meta.revision,digest:a.meta.digest,account:account)
    }
    func testCompareExactCellsAcrossReorderedColumnsAndRowsAndMultilineKeys()throws {
        let base=source(Data()),versions=[survey(base,"102"),survey(base,"101")]
        let label="West 🏞\nBank"
        let a=table(versions,1,headers:["Place","Responses","Voluntary"],rows:[[label,"40","Yes"],["North","12","Yes"]])
        let b=table(versions,0,headers:["Voluntary","Place","Responses"],rows:[["Yes","North","12"],["Yes",label,"38"]])
        let pair=try compare(a,b)
        XCTAssertThrowsError(try pair.changes(key:"Voluntary"))
        XCTAssertThrowsError(try pair.changes(key:nil))
        let changes=try pair.changes(key:"Place")
        XCTAssertEqual(changes.count,1)
        let change=try XCTUnwrap(changes.first)
        XCTAssertEqual(change.label,label+" · Responses")
        XCTAssertEqual(change.previous?.text,"40")
        XCTAssertEqual(change.current?.text,"38")
        let current=try XCTUnwrap(change.current)
        let cell=try XCTUnwrap(pair.cell(current,key:"Place"))
        XCTAssertEqual(cell.position["key"],.string("Place"))
        XCTAssertEqual(cell.position["row"],.string(label))
        XCTAssertEqual(cell.position["column"],.string("Responses"))
        XCTAssertNil(pair.cell(try XCTUnwrap(change.previous),key:"Place"))
        for (side,input,index,column) in [(change.previous,a,0,2),(change.current,b,1,3)] {
            let spot=try XCTUnwrap(side?.spot)
            XCTAssertEqual(spot.part,index);XCTAssertEqual(spot.revision,input.meta.revision)
            let row=try XCTUnwrap(input.details?.locations[index].text)
            XCTAssertEqual((row as NSString).substring(with:NSRange(location:spot.start,length:spot.end-spot.start)),side?.text)
            XCTAssertTrue(side?.location.contains(String(column))==true)
        }
    }
    func testCompareDoesNotGuessAtDuplicateMissingOrBlankKeys()throws {
        let base=source(Data()),versions=[survey(base,"102"),survey(base,"101")]
        let a=table(versions,1,headers:["Place","Count"],rows:[["West","40"]])
        for key in ["West","  "] {
            let b=table(versions,0,headers:["Count","Place"],rows:[["38","West"],["39",key]])
            let pair=try compare(a,b)
            XCTAssertThrowsError(try pair.changes(key:"Place"))
            XCTAssertThrowsError(try pair.changes(key:"Region"))
        }
        let duplicate=table(versions,0,headers:["Place","Place"],rows:[["West","38"]])
        XCTAssertThrowsError(try compare(a,duplicate))
        var bad=a
        bad.details?.locations=[]
        XCTAssertThrowsError(try compare(bad,table(versions,0,headers:["Place","Count"],rows:[["West","38"]])))
    }
    func testCompareRetainedVersionAdditionsRemovedColumnsAndEmptyCellAreDistinct()throws {
        let base=source(Data()),versions=[survey(base,"101"),survey(base,"102")]
        let a=table(versions,1,headers:["Place","Count","Unit"],rows:[["West","38","cm"],["South","1","cm"]])
        let b=table(versions,0,headers:["Place","Count","Day"],rows:[["West","","Tue"],["North","5","Wed"]])
        let changes=try compare(a,b).changes(key:"Place")
        XCTAssertEqual(changes.count,5)
        XCTAssertEqual(changes.first?.current?.text,"")
        XCTAssertNil(changes.first?.current?.spot)
        XCTAssertEqual(changes.filter{$0.previous==nil}.count,2)
        XCTAssertEqual(changes.filter{$0.current==nil}.count,2)
    }
    func testCompareOnlyReadingExactOwnerFileVersionAndDigest()throws {
        let base=source(Data()),versions=[survey(base,"102"),survey(base,"101")]
        let a=table(versions,1,headers:["Place","Count"],rows:[["West","40"]])
        let b=table(versions,0,headers:["Count","Place"],rows:[["38","West"]])
        var book=notebook([b.meta])
        let target=try XCTUnwrap(EvidenceFile(b.meta,space:space,in:book.account))
        XCTAssertThrowsError(try SourceComparison(a,b,target:target,revision:"103",account:book.account))
        XCTAssertThrowsError(try SourceComparison(a,b,target:target,revision:"101",digest:b.meta.digest,account:book.account))
        let foreign=survey(source(Data()),"101")
        let other=table([b.meta,foreign],1,headers:["Place","Count"],rows:[["West","40"]])
        XCTAssertThrowsError(try compare(other,b))
        XCTAssertThrowsError(try compare(b,a))
        book.account?.library?.files=[]
        XCTAssertThrowsError(try SourceComparison(a,b,target:target,revision:"101",account:book.account))
    }
    func testCompareSearchablePagesDoNotTreatScansAsTextOrInventMissingLines()throws {
        let base=source(Data()),versions=[survey(base,"102",kind:"pdf"),survey(base,"101",kind:"pdf")]
        func pdf(_ i:Int,_ pages:[(Int,String)])->FileViewData {
            let locations=pages.map{FileViewData.Location(label:"Page \($0.0)",text:$0.1,page:$0.0)}
            return FileViewData(meta:versions[i],versions:versions,details:FileViewData.Details(locations:locations))
        }
        let a=pdf(1,[(1,"📝"),(2,"count 40"),(3,"")])
        let b=pdf(0,[(1,"📝"),(2,"count 38"),(4,String(repeating:"T",count:16001))])
        let changes=try compare(a,b).changes(key:nil)
        XCTAssertEqual(changes.map(\.label),["Page 2","Page 3","Page 4"])
        XCTAssertEqual(changes.first?.current?.spot?.part,1)
        XCTAssertNil(changes.last?.current?.spot)
        XCTAssertNil(changes[1].previous?.spot)
        XCTAssertThrowsError(try compare(a,pdf(0,[(1,"A"),(1,"B")])).changes(key:nil))
    }
    func testChangedDeadlineCanRefreshOnlyAnIdenticalTaskPassageAfterApproval()throws {
        let base=source(Data()),versions=["102","101"].map{survey(base,$0,provider:"box",kind:"text")}
        let meta=versions[0],day="2037-03-19",earlier="2037-03-18",line="River 💧 Label readings."
        let prefix="River 💧 ".utf16.count
        let old=SourceSpot(file:meta.file,revision:"101",part:1,start:prefix,end:line.utf16.count)
        let task=ProjectTask(title:"Check times",due:earlier,note:note,source:old)
        let original=try XCTUnwrap(notebook([meta]).account)
        var account=Account(version:1,owner:owner,name:original.name,device:device,identity:"workos",
            cursor:"9",devices:[],spaces:[Space(id:space,title:"Course",organization:Organization(tasks:[task]))],
            notes:original.notes,reviews:[],worker:original.worker,library:original.library,offlineUntil:original.offlineUntil)
        account.library?.box=[BoxSource(account:"field",label:"Example",item:"1",grant:"read",sample:false,folder:nil,
            file:meta.file,revision:"102",status:"active",space:space)]
        let plan=Preparation.Plan(steps:[],source:SourceSpot(file:meta.file,revision:"102",part:0,start:0,end:day.utf16.count),
            reason:"Review",quote:day,deadline:day)
        let job=Preparation(id:newID(),space:space,file:meta.file,revision:"102",provider:"box",mode:"workspace",
            outcome:"Readings",zone:"UTC",state:"review",progress:"",requestedBy:"iPad",scheduledAt:1,runAt:1,expires:5,
            minutes:30,version:4,ceilingCents:5,attempts:[],plan:plan,previousRevision:"101",followRevision:true)
        account.library?.schedule=PreparationPolicy(enabled:true,version:3,mode:"workspace",jobs:[job],
            taskRevision:true,taskLink:true,deadlineRevision:true)
        let target=try XCTUnwrap(EvidenceFile(meta,space:space,in:account))
        func data(_ index:Int,_ date:String,_ text:String,_ place:Int=2)->FileViewData {
            FileViewData(meta:versions[index],versions:versions,details:.init(locations:[
                .init(label:"Line 1",text:date,line:1),.init(label:"Line \(place)",text:text,line:place)]))
        }
        func pair(_ text:String,_ place:Int=2)throws->SourceComparison {
            try SourceComparison(data(1,earlier,line),data(0,day,text,place),target:target,revision:"101",account:account)
        }
        func matching(_ pair:SourceComparison)throws->[TaskPassageChange] {
            try TaskPassageChange.matchingTasks(in:pair,changes:pair.changes(key:nil),session:job.id,target:target,account:account)
        }
        let comparison=try pair(line)
        XCTAssertEqual(try comparison.changes(key:nil).map(\.label),["Line 1"])
        let selection=try XCTUnwrap(matching(comparison).first)
        XCTAssertTrue(selection.current(in:account))
        XCTAssertEqual(selection.before,"Label readings.")
        XCTAssertEqual(selection.before,selection.after)
        XCTAssertEqual(selection.previous,old)
        XCTAssertEqual(selection.source,SourceSpot(file:meta.file,revision:"102",part:1,start:old.start,end:old.end))
        XCTAssertEqual(selection.proposedDay,day)
        XCTAssertNil(selection.command("Another title"))
        let action=try XCTUnwrap(selection.command(task.title))
        XCTAssertEqual(action["source"],.object(selection.source.fields))
        XCTAssertEqual(action["previous"],.object(old.fields))
        XCTAssertEqual(action["cursor"],.string("9"))
        XCTAssertNil(action["day"])
        XCTAssertEqual(account.spaces.first?.details.tasks.first?.fields,task.fields)
        XCTAssertTrue(try matching(pair(line+" Later.")).isEmpty)
        XCTAssertTrue(try matching(pair(line,3)).isEmpty)
        let changed=try pair("Record new times.")
        let edits=try changed.changes(key:nil)
        XCTAssertEqual(TaskPassageChange.choices(for:edits[1],session:job.id,target:target,in:account).first?.id,task.id)
        account.library?.schedule?.taskLink=false
        XCTAssertFalse(selection.current(in:account))
        XCTAssertTrue(try matching(comparison).isEmpty)
        account.library?.schedule?.taskLink=true
        account.library?.box?[0].status="revoked"
        XCTAssertFalse(selection.current(in:account))
        XCTAssertTrue(try matching(comparison).isEmpty)
    }
    func testRenewalPinsBlockedJobToTheNewRevisionAndCurrentPermission()throws {
        let meta=survey(source(Data()),"102",provider:"box-sample")
        var account=try XCTUnwrap(notebook([meta]).account)
        let prior=Preparation(id:newID(),space:space,file:meta.file,revision:"101",provider:meta.provider,
            mode:"simulation",outcome:"Review responses",zone:"UTC",state:"blocked",progress:"",requestedBy:"iPad",
            scheduledAt:1,runAt:1,expires:5,minutes:25,version:4,ceilingCents:5,attempts:[])
        account.library?.schedule=PreparationPolicy(enabled:true,version:3,mode:"simulation",until:2000,ceilingCents:5,jobs:[prior])
        let now=Date(timeIntervalSince1970:1)
        XCTAssertNil(SessionRenewal(prior.id,account:account,now:now))
        account.library?.box=[BoxSource(account:"field",label:"Example",item:"1",grant:"read",sample:true,folder:nil,
            file:meta.file,revision:"102",status:"active",space:space)]
        let fresh=try XCTUnwrap(SessionRenewal(prior.id,account:account,now:now))
        XCTAssertEqual(fresh.goal,prior.outcome);XCTAssertEqual(fresh.minutes,25)
        XCTAssertEqual(fresh.target.meta.revision,"102")
        XCTAssertNil(SessionRenewal(prior.id,account:account,now:Date(timeIntervalSince1970:2)))
        account.library?.box?[0].status="revoked"
        XCTAssertNil(SessionRenewal(prior.id,account:account,now:now))
        account.library?.box?[0].status="active"
        account.library?.box?[0].revision="101"
        XCTAssertNil(SessionRenewal(prior.id,account:account,now:now))
    }
}
