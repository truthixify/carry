#if !targetEnvironment(simulator) || !DEBUG || !CARRY_RECOVERY
#error("Duration checks require the simulator-only recovery build.")
#endif
import XCTest
@testable import Carry

// tests/native/focus-duration.ts starts a fresh process for each observation.
// No timer callback, account or running client exists between measurements.
final class FocusDurationTests:XCTestCase {
    func testMeasureIntervalAfterExit() throws {
        let env=ProcessInfo.processInfo.environment
        let key=try XCTUnwrap(env["CARRY_TIMER_RUN"].flatMap(UUID.init(uuidString:)))
        let stage=try XCTUnwrap(env["CARRY_TIMER_STAGE"])
        let dir=FileManager.default.temporaryDirectory.appending(path:"carry-cycle-"+key.uuidString)
        let files=DeviceStore(directory:dir)
        var book=try files.read(nil)
        let now=FocusAnchor.now
        switch stage {
        case "start":
            XCTAssertNil(book.timer)
            let value=AgendaValue(kind:.task,title:"River bends",start:AgendaStamp(day:"2027-03-01",zone:"UTC",minute:540),private:false)
            let series=try book.schedule(.set(value,space:AgendaStore.local))
            var program=try XCTUnwrap(series.occurrence(0,in:.current)).focusProgram
            program.cycles=1
            program.long=1
            try book.controlFocus(.init(kind:.start,program:program),now:now)
            try files.write(book,session:nil)
        case "middle","before","break","finish":
            let clock=try XCTUnwrap(book.timer)
            let time=book.focusTime(for:clock,now:now)
            XCTAssertFalse(time.uncertain)
            XCTAssertEqual(clock.phase,stage=="finish" ? .longBreak:.work)
            XCTAssertEqual(clock.ended(at:time.at),stage=="break" || stage=="finish")
            XCTAssertEqual(book.events.first?.history.count,0)
            if stage=="break" || stage=="finish" {
                try book.controlFocus(.init(kind:stage=="finish" ? .finish:.advance,progress:"Located bend",next:"Check scale"),now:now)
                try files.write(book,session:nil)
            }
        case "reopen":
            let record=try XCTUnwrap(book.focusHistory.first)
            XCTAssertNil(book.timer)
            XCTAssertEqual(record.workTime,1_500_000)
            XCTAssertEqual(record.restTime,60_000)
            XCTAssertEqual(record.next,"Check scale")
            XCTAssertEqual(book.events.first?.history.count,0)
            try FileManager.default.removeItem(at:dir)
        default:XCTFail("Choose an observation stage.")
        }
        let record=try XCTUnwrap(book.focusHistory.first)
        let read=book.focusTime(for:record,now:now)
        print("CARRY_CYCLE \(now.continuous) \(read.at-record.started) \(record.elapsed(at:read.at)) \(record.time(at:read.at))")
    }
}
