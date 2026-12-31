import Foundation

extension Date {
    var alertMS:Int64 {Int64((timeIntervalSince1970*1000).rounded())}
}

enum AlertFamily:String,Codable,CaseIterable,Identifiable {
    case wake,brief,task,calendar,deadline,focus,practice,offline,sync,job,question,access
    var id:String {rawValue}
    var title:String {
        switch self {
        case .wake:return "Wake alarms"
        case .brief:return "Morning and evening briefs"
        case .task:return "Tasks and routines"
        case .calendar:return "Classes and study blocks"
        case .deadline:return "Deadlines and exams"
        case .focus:return "Focus and breaks"
        case .practice:return "Practice"
        case .offline:return "Offline preparation"
        case .sync:return "Sync and sources"
        case .job:return "Jobs and tools"
        case .question:return "Questions"
        case .access:return "Account and access"
        }
    }
    var icon:String {
        switch self {
        case .wake:return "alarm"
        case .brief:return "sun.horizon"
        case .task:return "checklist"
        case .calendar:return "calendar"
        case .deadline:return "flag"
        case .focus:return "timer"
        case .practice:return "rectangle.stack"
        case .offline:return "arrow.down.circle"
        case .sync:return "arrow.triangle.2.circlepath"
        case .job:return "gearshape.2"
        case .question:return "bubble.left"
        case .access:return "person.crop.circle"
        }
    }
    var defaults:AlertDelivery {
        switch self {
        case .wake,.task,.focus,.deadline,.calendar,.brief:return .immediate
        default:return .inbox
        }
    }
}
enum AlertDelivery:String,Codable,CaseIterable {
    case inbox,immediate,digest,muted
    var label:String {
        switch self {
        case .inbox:return "Inbox only"
        case .immediate:return "When due"
        case .digest:return "Daily group"
        case .muted:return "Muted"
        }
    }
}
enum AlertPermission:String,Codable {
    case undecided,denied,allowed,unavailable,quiet
    var canSchedule:Bool {self == .allowed || self == .quiet}
    var label:String {
        switch self {
        case .undecided:return "Not requested"
        case .unavailable:return "Unavailable"
        case .denied:return "Off in Settings"
        case .allowed:return "Allowed"
        case .quiet:return "Quiet delivery"
        }
    }
}
struct QuietPeriod:Codable,Equatable {
    var day:Int
    var start=22*60
    var end=7*60
}
struct AlertPreferences:Codable,Equatable {
    var modes:[String:AlertDelivery]=[:]
    var devices:[String]=[]
    var quiet:[QuietPeriod]=[]
    var zone=TimeZone.current.identifier
    var travels=true
    var digest=8*60
    var lead=10
    var snooze=10
    var muted:[String]=[]
    var grouped:[String]=[]
    var privatePreview=true
    var sound=true
    var badge=true
    var center=true
    var alarmTimer=false
    func mode(_ category:AlertFamily,_ project:String?=nil)->AlertDelivery {
        let choice=modes[category.rawValue] ?? category.defaults
        guard let project,category != .focus,category != .wake else {return choice}
        if muted.contains(project) {return .muted}
        if grouped.contains(project),choice == .immediate {return .digest}
        return choice
    }
    func timeZone(_ local:TimeZone)->TimeZone {travels ? local:TimeZone(identifier:zone) ?? local}
    func nextAllowed(_ date:Date,local:TimeZone)->Date? {
        let zone=timeZone(local),cal=Calendar.agenda(zone)
        var time=date
        for _ in 0...7 {
            let weekday=cal.isoWeekday(time)
            let minute=cal.component(.hour,from:time)*60+cal.component(.minute,from:time)
            let active=quiet.filter{period in
                let overnight=period.start>period.end
                if period.day==weekday {return minute>=period.start && (overnight || minute<period.end)}
                return overnight && period.day%7+1==weekday && minute<period.end
            }
            guard !active.isEmpty else {return time}
            guard let end=active.compactMap({p->Date? in
                let tomorrow=p.day==weekday && p.start>p.end
                guard let day=cal.move(cal.dayKey(time),by:tomorrow ? 1:0) else {return nil}
                return AgendaStamp(day:day,zone:zone.identifier,minute:p.end).instant(adjustGap:true)
            }).max(),end>time else {return nil}
            time=end
        }
        return nil
    }
    func nextDigest(_ date:Date,local:TimeZone)->Date? {
        let zone=timeZone(local),cal=Calendar.agenda(zone)
        for offset in 0...2 {
            if let day=cal.move(cal.dayKey(date),by:offset),
               let result=AgendaStamp(day:day,zone:zone.identifier,minute:digest).instant(adjustGap:true),result>=date {
                return nextAllowed(result,local:local)
            }
        }
        return nil
    }
}

struct AlertSpec:Codable,Equatable {
    enum Kind:String,Codable,CaseIterable {
        case wake,morning,evening,reminder,departure
        var title:String {
            switch self {
            case .wake:return "Wake alarm"
            case .morning:return "Morning plan"
            case .evening:return "Evening review"
            case .reminder:return "Reminder"
            case .departure:return "Prepare for offline work"
            }
        }
        var family:AlertFamily {
            switch self {
            case .wake:return .wake
            case .morning,.evening:return .brief
            case .reminder:return .task
            case .departure:return .offline
            }
        }
    }
    var kind:Kind
    var title:String
    var day:String
    var minute=390
    var zone=TimeZone.current.identifier
    var late=false
    var travels=true
    var weekdays:[Int]=[]
    var count:Int?
    var until:String?
    var snooze=10
    var devices:[String]
    var spaces:[String]=[]
    var alarm=false
    var overrideQuiet=false

    func dayAllowed(_ key:String)->Bool {
        guard key>=day,until==nil || key<=until! else {return false}
        guard !weekdays.isEmpty else {return key==day}
        let cal=Calendar.agenda(.gmt)
        guard let date=cal.fromDay(key),let first=cal.fromDay(day),weekdays.contains(cal.isoWeekday(date)) else {return false}
        return count.map{priorCount(to:date,from:first)<$0} ?? true
    }
    private func priorCount(to date:Date,from first:Date)->Int {
        let n=max(0,Int(date.timeIntervalSince(first)/86400))
        let weekday=Calendar.civil.isoWeekday(first)
        var ordinal=n/7*weekdays.count
        for offset in 0..<(n%7) where weekdays.contains((weekday-1+offset)%7+1) {ordinal+=1}
        return ordinal
    }
    func starting(on key:String)->AlertSpec {
        var value=self
        if let count,let date=Calendar.civil.fromDay(key),let first=Calendar.civil.fromDay(day) {
            value.count=max(1,count-priorCount(to:date,from:first))
        }
        value.day=key
        return value
    }
    func only(on key:String)->AlertSpec {
        var value=self
        value.day=key
        value.weekdays=[];value.count=nil;value.until=nil
        return value
    }
    func stamp(_ key:String,local:TimeZone)->AgendaStamp {
        AgendaStamp(day:key,zone:travels ? local.identifier:zone,minute:minute,late:late)
    }
    var valid:Bool {
        !title.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty && title.utf16.count<=140 &&
            (0..<1440).contains(minute) && TimeZone(identifier:zone) != nil && !devices.isEmpty &&
            (1...180).contains(snooze) && (!overrideQuiet || alarm) && (!alarm || kind == .wake) &&
            (until==nil || until!>=day) && (!weekdays.isEmpty || (until==nil && count==nil)) &&
            (count.map{(1...3650).contains($0)} ?? true) && Set(weekdays).count==weekdays.count &&
            weekdays.allSatisfy{(1...7).contains($0)} && day>="1900-01-01" && day<="2199-12-31" &&
            (until.map{$0<="2199-12-31" && Calendar.civil.fromDay($0) != nil} ?? true) &&
            Calendar.civil.fromDay(day) != nil
    }
}
struct AlertSchedule:Codable,Equatable,Identifiable {
    let id:String
    var version=1
    var segments:[AlertSpec]
    var cancelled:Bool?
    struct Slot:Codable,Equatable {
        let version:Int
        let spec:AlertSpec
    }
    var segmentVersions:[Int]?
    var exceptions:[Slot]?
    var revisions:[Int] {
        guard let segmentVersions,segmentVersions.count==segments.count else {
            return Array(repeating:version,count:segments.count)
        }
        return segmentVersions
    }
    func segment(on day:String)->AlertSpec? {
        guard cancelled != true,let s=segments.last(where:{$0.day<=day}),s.dayAllowed(day) else {return nil}
        return s
    }
    func slot(on day:String)->Slot? {
        guard cancelled != true,let index=segments.lastIndex(where:{$0.day<=day}),segments[index].dayAllowed(day) else {return nil}
        return exceptions?.first{$0.spec.day==day} ?? Slot(version:revisions[index],spec:segments[index])
    }
    func spec(on day:String)->AlertSpec? {slot(on:day)?.spec}
}
struct AlertRef:Codable,Equatable,Hashable {
    enum Origin:String,Codable {case message,schedule,agenda,deadline,timer,local}
    let origin:Origin
    let id:String
    let version:Int
    var index=0
    var lead=0
    var scheduleDay:String? {
        guard origin == .schedule,lead==0 else {return nil}
        let key=String(index)
        guard key.count==8 else {return nil}
        return String(key.prefix(4))+"-"+String(key.dropFirst(4).prefix(2))+"-"+String(key.suffix(2))
    }
    func key(_ owner:String)->String {
        Data(["carry-alert-v1",owner,origin.rawValue,id,String(version),String(index),String(lead)].joined(separator:"|").utf8).sha256
    }
}
struct AlertMark:Codable,Equatable,Identifiable {
    struct Entry:Codable,Equatable {let at:Int64;let device,action,operation:String}
    let id:String
    let ref:AlertRef
    var read=false
    var archived=false
    var stopped:Bool?
    var snoozed:Int64?
    var history:[Entry]=[]
}
struct AlertMessage:Codable,Equatable,Identifiable {
    let id:String
    let category:AlertFamily
    let source,target:String
    let space,note:String?
    let version:Int
    let created,expires:Int64
    let needed,active:Bool
    var ref:AlertRef {AlertRef(origin:.message,id:id,version:version)}
}
struct AlertRequestInfo:Codable,Equatable,Hashable {
    let key:String
    let at:Int64
    let alarm:Bool
}
struct AlertWindow:Codable,Equatable {
    var device:String?
    var checked:Int64
    var permission,alarms:AlertPermission
    var next,gap:Int64?
    var requests:[AlertRequestInfo]=[]
}
struct AlertBox:Codable,Equatable {
    var version=0
    var preferences:AlertPreferences?
    var schedules:[AlertSchedule]=[]
    var marks:[AlertMark]=[]
    var messages:[AlertMessage]=[]
    var windows:[AlertWindow]=[]
    var groups:[[String]]?
    var prefs:AlertPreferences {preferences ?? AlertPreferences()}
    func stopped(_ id:String,day:String)->Bool {
        marks.contains{$0.stopped==true && $0.ref.id==id && $0.ref.scheduleDay==day}
    }
}
