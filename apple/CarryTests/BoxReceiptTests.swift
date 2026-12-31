import XCTest
@testable import Carry

extension LastBarTests {
    func testBoxReceiptNeedsACompletedDecisionAndTheSameProjectConnection()throws {
        let file=source(Data("Example".utf8))
        var account=try XCTUnwrap(notebook([file]).account)
        let connection=newID(),item=newID(),decision=newID()
        let link=BoxSource(account:"field",label:"Field course",item:"41001",grant:"Test",sample:true,
            folder:"71001",id:connection,file:file.file,revision:"101",status:"active",space:space)
        account.library?.box=[link]
        let copy:SectionBlock=["connection":.string(connection),"file":.string(file.file),"item":.string(item),
            "folder":.string("71001"),"sample":.bool(true),"name":.string("Study.txt"),"resultRevision":.string("1")]
        func value(_ state:String,owner:String?=nil,space:String?=nil)->Decision {
            Decision(box:copy,id:decision,owner:owner ?? self.owner,space:space ?? self.space,
                state:state,notice:"read",authority:"",sourceTitle:"",targetTitle:"",version:1,createdAt:1,expiresAt:2,
                proposal:[:],history:[])
        }
        let completed=value("completed")
        let receipt=try XCTUnwrap(BoxReceipt(completed,in:account))
        XCTAssertEqual(receipt.request.action,"verifyBoxCopy")
        XCTAssertEqual(receipt.request.space,space)
        XCTAssertEqual(receipt.request.decision,decision)
        XCTAssertNil(receipt.request.operation)
        XCTAssertNil(receipt.request.command)
        let match=BoxCheck(space:space,decision:decision,item:item,revision:"1",sample:true,checkedAt:5,original:.same,copy:.same)
        XCTAssertTrue(match.matches(receipt))
        let later=BoxCheck(space:space,decision:decision,item:item,revision:"2",sample:true,checkedAt:5,original:.same,copy:.same)
        XCTAssertFalse(later.matches(receipt))
        let live=BoxCheck(space:space,decision:decision,item:item,revision:"1",sample:false,checkedAt:5,original:.same,copy:.same)
        XCTAssertFalse(live.matches(receipt))
        XCTAssertNil(BoxReceipt(value("completed",owner:newID()),in:account))
        XCTAssertNil(BoxReceipt(value("completed",space:newID()),in:account))
        for state in ["approved","applying","unknown","changed","withdrawn"] {
            XCTAssertNil(BoxReceipt(value(state),in:account))
        }
        account.library?.box?[0].status="revoked"
        XCTAssertNil(BoxReceipt(completed,in:account))
        account.library?.box=[]
        XCTAssertNil(BoxReceipt(completed,in:account))
    }
}
