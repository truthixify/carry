import Foundation

// Dates without a clock (including all-day deadlines) keep their civil day.
// Timed entries use the event's zone, even when the viewing device travels.
struct AgendaStamp:Codable,Hashable {
    var day:String
    var zone:String
    var minute:Int?
    var late:Bool?

    init(day:String,zone:String,minute:Int?=nil,late:Bool?=nil) {
        self.day=day;self.zone=zone;self.minute=minute;self.late=late
    }
    init(_ date:Date,zone:TimeZone,allDay:Bool=false) {
        let cal=Calendar.agenda(zone)
        day=cal.dayKey(date)
        self.zone=zone.identifier
        if !allDay {
            let parts=cal.dateComponents([.hour,.minute],from:date)
            minute=(parts.hour ?? 0)*60+(parts.minute ?? 0)
            if let earlier=instant(),date.timeIntervalSince(earlier)>60 {late=true}
        }
    }

    var timeZone:TimeZone? {TimeZone(identifier:zone)}
    func instant(deadline:Bool=false,adjustGap:Bool=false,displayDayIn zone:TimeZone?=nil)->Date? {
        guard let sourceZone=timeZone else {return nil}
        let cal=Calendar.agenda(minute==nil ? (zone ?? sourceZone):sourceZone)
        guard let midnight=cal.fromDay(day) else {return nil}
        guard let minute else {return deadline ? cal.date(byAdding:.day,value:1,to:midnight):midnight}
        guard (0..<1440).contains(minute) else {return nil}
        var components=cal.dateComponents([.year,.month,.day],from:midnight)
        components.hour=minute/60
        components.minute=minute%60
        components.second=0
        // Constructing the date with all the wall-clock components keeps
        // the minute offset across a gap, including half-hour transitions.
        guard let first=cal.date(from:components),cal.dayKey(first)==day else {return nil}
        let exact=cal.component(.hour,from:first)*60+cal.component(.minute,from:first)==minute
        guard exact else {return adjustGap ? first:nil}
        if late==true,let last=cal.date(bySettingHour:minute/60,minute:minute%60,second:0,of:midnight,
            matchingPolicy:.strict,repeatedTimePolicy:.last,direction:.forward),cal.dayKey(last)==day {
            return last
        }
        return first
    }
    var ambiguous:Bool {
        var first=self,last=self
        first.late=nil;last.late=true
        return minute != nil && first.instant() != last.instant()
    }
    func shifted(days:Int)->Self? {
        guard let day=Calendar.civil.move(self.day,by:days) else {return nil}
        var next=self;next.day=day
        return next
    }
    func display(in zone:TimeZone)->String {
        guard let date=instant(adjustGap:true,displayDayIn:zone) else {return day}
        return date.agendaText(.dateTime.day().month(.abbreviated).year(),in:zone) +
            (minute==nil ? " · All day":" · "+date.agendaText(.dateTime.hour().minute(),in:zone))
    }
}

extension Date {
    func agendaText(_ format:Date.FormatStyle,in zone:TimeZone,locale:Locale = .current)->String {
        var style=format.locale(locale)
        style.calendar=Calendar.agenda(zone)
        style.calendar.locale=locale
        style.timeZone=zone
        return formatted(style)
    }
}

extension Calendar {
    static func agenda(_ zone:TimeZone)->Self {
        var calendar=Calendar(identifier:.gregorian)
        calendar.timeZone=zone
        calendar.firstWeekday=2
        calendar.minimumDaysInFirstWeek=4
        return calendar
    }
    static let civil=Calendar.agenda(.gmt)
    func dayKey(_ date:Date)->String {
        let p=dateComponents([.year,.month,.day],from:date)
        return String(format:"%04d-%02d-%02d",p.year ?? 0,p.month ?? 0,p.day ?? 0)
    }
    func fromDay(_ day:String)->Date? {
        let parts=day.split(separator:"-").compactMap{Int($0)}
        guard parts.count==3,(1900...2199).contains(parts[0]),
              let result=date(from:DateComponents(year:parts[0],month:parts[1],day:parts[2])),
              dayKey(result)==day else {return nil}
        return startOfDay(for:result)
    }
    func move(_ day:String,by offset:Int)->String? {
        guard let anchor=fromDay(day),let date=date(byAdding:.day,value:offset,to:anchor) else {return nil}
        return dayKey(date)
    }
    func isoWeekday(_ date:Date)->Int {(component(.weekday,from:date)+5)%7+1}
    func weekStart(_ date:Date)->Date {
        self.date(byAdding:.day,value:1-isoWeekday(date),to:startOfDay(for:date)) ?? startOfDay(for:date)
    }
    func monthEnd(_ date:Date)->Date {
        guard let interval=dateInterval(of:.month,for:date) else {return date}
        return startOfDay(for:interval.end.addingTimeInterval(-1))
    }
}

struct AgendaRule:Codable,Equatable {
    enum Frequency:String,Codable,CaseIterable {case daily,weekly,monthly,yearly}
    var frequency:Frequency = .weekly
    var interval=1
    var weekdays:[Int]=[]
    var count:Int?
    var until:String?
    var monthEnd:Bool?

    func date(from anchor:Date,index n:Int)->Date? {
        guard n>=0,n<=100_000,interval>0,interval<=100,n<(count ?? 100001) else {return nil}
        let cal=Calendar.civil
        let date:Date?
        switch frequency {
        case .daily:date=cal.date(byAdding:.day,value:n*interval,to:anchor)
        case .weekly:
            let initial=cal.isoWeekday(anchor)
            let list=weekdays.isEmpty ? [initial]:weekdays.sorted()
            guard let first=list.firstIndex(of:initial) else {return nil}
            let ordinal=n+first
            let days=(ordinal/list.count)*7*interval+list[ordinal%list.count]-initial
            date=cal.date(byAdding:.day,value:days,to:anchor)
        case .monthly:
            let shifted=cal.date(byAdding:.month,value:n*interval,to:anchor)
            date=monthEnd==true ? shifted.map(cal.monthEnd):shifted
        case .yearly:date=cal.date(byAdding:.year,value:n*interval,to:anchor)
        }
        guard let date,cal.component(.year,from:date)<=2199 else {return nil}
        if let until,cal.dayKey(date)>until {return nil}
        return date
    }
}

struct AgendaSegment:Codable,Equatable {
    let index:Int
    var value:AgendaValue
    var original:AgendaStamp?
    func stamp(at position:Int)->AgendaStamp? {
        if index==position {return value.start}
        guard let start=Calendar.civil.fromDay(value.start.day),
              let result=value.rule?.date(from:start,index:position-index) else {return nil}
        var stamp=value.start
        stamp.day=Calendar.civil.dayKey(result)
        return stamp
    }
    // Jump into the requested range without iterating every day since the
    // beginning of a long-running timetable.
    func firstIndex(onOrAfter day:String,limit:Int)->Int {
        if value.start.day>=day {return index}
        guard value.rule != nil else {return limit}
        var lo=index,hi=limit
        while lo<hi {
            let mid=lo+(hi-lo)/2
            if let candidate=stamp(at:mid),candidate.day<day {lo=mid+1}
            else {hi=mid}
        }
        return lo
    }
}
