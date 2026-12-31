import Foundation
import Darwin

struct FocusProgram:Codable,Equatable {
    enum Mode:String,Codable,CaseIterable {
        case pomodoro,custom,open
        var title:String {self == .open ? "Open ended":rawValue.capitalized}
    }
    let space,entry:String
    let index,entryVersion:Int
    var mode:Mode = .pomodoro
    var work=25
    var short=5
    var long=15
    var cycles=4
    var goal:String
    var note:String?

    var valid:Bool {
        (mode == .open ? work==0:(1...720).contains(work)) && (1...120).contains(short) &&
            (1...240).contains(long) && (1...12).contains(cycles) && !goal.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty && goal.utf16.count<=500
    }
}
extension AgendaOccurrence {
    var canFocus:Bool {state == .open && !value.private && [.routine,.task,.session].contains(value.kind)}
    var focusProgram:FocusProgram {
        FocusProgram(space:space,entry:entry,index:index,entryVersion:version,
                     goal:value.goal.isEmpty ? value.title:value.goal,note:value.note)
    }
}

// Compare a sleep-inclusive monotonic clock with the UTC clock. Never use
// locale-sensitive calendar arithmetic for a duration or assume a reboot is a pause.
struct FocusAnchor:Codable,Equatable {
    var wall:Int64
    var continuous:Int64
    static var now:Self {
        var units=mach_timebase_info_data_t()
        mach_timebase_info(&units)
        return Self(wall:Int64(Date().timeIntervalSince1970*1000),
                    continuous:Int64(Double(mach_continuous_time())*Double(units.numer)/Double(units.denom)/1_000_000))
    }
    func reading(_ now:Self)->(at:Int64,uncertain:Bool) {
        let passed=now.continuous-continuous
        let shifted=abs(now.wall-wall-passed)>5_000
        if passed<0 {return (max(wall,now.wall),true)}
        return (wall+passed,shifted)
    }
}

struct FocusRecord:Codable,Identifiable,Equatable {
    enum Phase:String,Codable {
        case work,shortBreak,longBreak,finished
        var title:String {
            switch self {
            case .work:return "Focus"
            case .shortBreak:return "Short break"
            case .longBreak:return "Long break"
            case .finished:return "Finished"
            }
        }
    }
    struct Interval:Codable,Equatable {
        let phase:Phase
        let elapsed,at:Int64
        let progress,next:String
    }
    struct Checkpoint:Codable,Equatable,Identifiable {
        let id,device:String
        let phase:Phase
        let elapsed,at:Int64
        let progress,next:String
    }
    struct Offer:Codable,Equatable {let to:String;let until:Int64}
    struct Event:Codable,Equatable {let kind:String;let at:Int64;let device:String;var operation:String?}
    let id:String
    var version:Int
    var device:String
    let program:FocusProgram
    var source:SourceSpot?
    var phase:Phase = .work
    let started:Int64
    var since:Int64
    var spent:Int64=0
    var limit:Int64
    var paused=false
    var completed=0
    var progress=""
    var next=""
    var intervals:[Interval]=[]
    var checkpoints:[Checkpoint]?
    var offer:Offer?
    var released:Bool?
    var log:[Event]=[]
    var finished:Bool {phase == .finished}
    var workTime:Int64 {intervals.filter{$0.phase == .work}.reduce(0){$0+$1.elapsed}}
    var restTime:Int64 {intervals.filter{$0.phase != .work}.reduce(0){$0+$1.elapsed}}
    func elapsed(at:Int64)->Int64 {
        let amount=spent+(paused ? 0:max(0,at-since))
        return limit==0 ? amount:min(limit,amount)
    }
    func ended(at:Int64)->Bool {limit>0 && elapsed(at:at)>=limit}
    func time(at:Int64)->String {
        let elapsed=elapsed(at:at)
        return Self.duration(limit==0 ? elapsed:limit-elapsed,roundingUp:limit>0)
    }
    func spokenTime(at:Int64,region:AccountPreferences)->String {
        let elapsed=elapsed(at:at)
        let seconds=limit==0 ? elapsed/1000:(limit-elapsed+999)/1000
        let formatter=DateComponentsFormatter()
        formatter.calendar=region.calendar
        formatter.allowedUnits=[.hour,.minute,.second]
        formatter.unitsStyle = .full
        formatter.zeroFormattingBehavior = .dropAll
        return formatter.string(from:TimeInterval(seconds)) ?? time(at:at)
    }
    static func duration(_ ms:Int64,roundingUp:Bool=false)->String {
        let sec=(ms+(roundingUp ? 999:0))/1000
        return sec>=3600 ? String(format:"%lld:%02lld:%02lld",sec/3600,sec/60%60,sec%60):String(format:"%02lld:%02lld",sec/60,sec%60)
    }
}

struct FocusControl:Codable,Equatable {
    enum Kind:String,Codable {
        case start,pause,resume,extend,advance,finish,checkpoint,offer,accept,decline,cancel,recover
        var handoff:Bool {[.offer,.accept,.decline,.cancel,.recover].contains(self)}
    }
    let kind:Kind
    var program:FocusProgram?
    var to:String?
    var minutes:Int?
    var progress:String?
    var next:String?
}
struct FocusCall:Codable,Equatable {
    var action="focus"
    let owner:String
    var operation=newID()
    let id:String
    let version:Int
    let at:Int64
    let command:FocusControl

    // Ownership is never predicted. Only a confirmed service reply may
    // change the controller, including when an acceptance reply was lost.
    func applying(_ original:FocusRecord?,device:String)throws->FocusRecord {
        let invalid=CarryIssue.service("focus","The session changed. Check the current timer before continuing.")
        var state:FocusRecord
        if command.kind == .start {
            guard version==0,original==nil,let p=command.program,p.valid else {throw invalid}
            state=FocusRecord(id:id,version:1,device:device,program:p,started:at,since:at,limit:Int64(p.work)*60_000)
        } else {
            guard let previous=original,previous.id==id,previous.version==version,
                  previous.device==device,previous.released != true,!previous.finished,at>=previous.since else {throw invalid}
            state=previous
            let elapsed=state.elapsed(at:at)
            switch command.kind {
            case .pause:
                guard !state.paused,!state.ended(at:at) else {throw invalid}
                state.spent=elapsed;state.since=at;state.paused=true
            case .resume:
                guard state.paused,!state.ended(at:at) else {throw invalid}
                state.paused=false;state.since=at
            case .extend:
                guard let length=command.minutes,(1...120).contains(length),state.limit>0,
                      state.limit+Int64(length)*60_000<=86_400_000 else {throw invalid}
                state.spent=elapsed;state.since=at;state.limit+=Int64(length)*60_000
            case .checkpoint,.advance,.finish:
                guard let progress=command.progress,let next=command.next,progress.utf16.count<=500,next.utf16.count<=500 else {throw invalid}
                state.progress=progress;state.next=next
                if command.kind == .checkpoint {
                    let saved=FocusRecord.Checkpoint(id:operation,device:device,phase:state.phase,
                        elapsed:elapsed,at:at,progress:progress,next:next)
                    state.checkpoints=Array(((state.checkpoints ?? [])+[saved]).suffix(40))
                } else {
                    guard command.kind == .finish || state.intervals.count<240 else {throw invalid}
                    state.intervals.append(.init(phase:state.phase,elapsed:elapsed,at:at,progress:progress,next:next))
                    state.since=at;state.spent=0;state.paused=false
                    if command.kind == .finish {
                        state.phase = .finished;state.paused=true;state.limit=0;state.offer=nil
                    } else if state.phase == .work {
                        state.completed+=1
                        let long=state.completed%state.program.cycles==0
                        state.phase=long ? .longBreak:.shortBreak
                        state.limit=Int64(long ? state.program.long:state.program.short)*60_000
                    } else {
                        state.phase = .work;state.limit=Int64(state.program.work)*60_000
                    }
                }
            default:throw invalid
            }
            state.version+=1
        }
        state.log.append(.init(kind:command.kind.rawValue,at:at,device:device,operation:operation))
        state.log=Array(state.log.suffix(240))
        return state
    }
}
