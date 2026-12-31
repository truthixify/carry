import Foundation

enum AgendaLayout:String,CaseIterable {
    case agenda="Agenda",day="Day",week="Week",month="Month"
}

struct AgendaSelection:Equatable {
    var day:String
    var zone:TimeZone
    var mode:AgendaLayout
    var project:String?
    var region:AccountPreferences
    var calendar:Calendar {
        var calendar=region.calendar
        calendar.timeZone=zone
        return calendar
    }
    func column(_ date:Date)->Int {
        (calendar.component(.weekday,from:date)-calendar.firstWeekday+7)%7
    }
    var focus:Date {calendar.fromDay(day) ?? calendar.startOfDay(for:Date())}

    init(_ book:Notebook,now:Date=Date()) {
        let saved=book.agenda
        region=book.region
        let tz=saved.zone.flatMap(TimeZone.init(identifier:)) ?? region.timeZone
        zone=tz
        day=saved.day ?? Calendar.agenda(tz).dayKey(now)
        mode=saved.layout.flatMap(AgendaLayout.init(rawValue:)) ?? .agenda
        if let project=saved.selectedProject,book.account?.spaces.contains(where:{$0.id==project})==true {
            self.project=project
        }
    }

    var range:DateInterval {
        // Changing the visible week must not change an ISO recurrence anchor.
        let start=mode == .week ? (calendar.date(byAdding:.day,value: -column(focus),to:focus) ?? focus):focus
        if mode == .month,let month=calendar.dateInterval(of:.month,for:focus) {return month}
        let length=mode == .agenda ? 14:(mode == .week ? 7:1)
        return DateInterval(start:start,end:calendar.date(byAdding:.day,value:length,to:start) ?? start)
    }
    var dates:[Date] {
        let window=range
        let count=calendar.dateComponents([.day],from:window.start,to:window.end).day ?? 0
        return (0..<max(0,count)).compactMap{calendar.date(byAdding:.day,value:$0,to:window.start)}
    }
    var header:String {
        switch mode {
        case .month:return focus.agendaText(.dateTime.month(.wide).year(),in:zone,locale:region.locale)
        case .week:
            return range.start.agendaText(.dateTime.month(.abbreviated).day(),in:zone,locale:region.locale) + " – " +
                range.end.addingTimeInterval(-1).agendaText(.dateTime.month(.abbreviated).day().year(),in:zone,locale:region.locale)
        default:return region.date(focus,in:zone,weekday:true)
        }
    }
    mutating func step(_ amount:Int) {
        let multiplier=mode == .agenda ? 14:(mode == .week ? 7:1)
        if let next=calendar.date(byAdding:mode == .month ? .month:.day,value:amount*multiplier,to:focus),
           Calendar.civil.fromDay(calendar.dayKey(next)) != nil {day=calendar.dayKey(next)}
    }
    func chosen(_ date:Date)->Self {
        var next=self
        next.day=calendar.dayKey(date)
        return next
    }
    func save(_ book:inout Notebook) {
        book.agenda.day=day
        book.agenda.zone=zone.identifier
        book.agenda.layout=mode.rawValue
        book.agenda.selectedProject=project
    }
}

struct AgendaDraft:Identifiable {
    let id=newID()
    var space:String
    var value:AgendaValue
    var series:AgendaSeries?
    var selected:AgendaOccurrence?
    var scope:AgendaScope = .series
    var existing:ProjectTask?
    var confirmedSource:SourceSpot?
    var deadlineSource:SourceSpot?
    var suggestedDeadline:AgendaStamp?
    var dateProof:SessionDateProof?
    var usingSuggestedDate=false

    mutating func chooseSuggestedDate(_ selected:Bool) {
        guard let suggestedDeadline,dateProof != nil,confirmedSource != nil,existing?.due==nil else {return}
        if selected && value.due==nil {
            usingSuggestedDate=true
            value.due=suggestedDeadline
        } else if !selected {
            if usingSuggestedDate && value.due==suggestedDeadline {value.due=nil}
            usingSuggestedDate=false
        }
    }
    var proposedMove=false

    init(space:String,day:String,zone:TimeZone,task:ProjectTask?=nil,now:Date=Date()) {
        self.space=space
        existing=task
        let current=AgendaStamp(now,zone:zone)
        var stamp=AgendaStamp(day:day,zone:zone.identifier,minute:540)
        if day==current.day,let minute=current.minute {
            stamp.minute=min(23*60+45,(minute/15+1)*15)
        }
        value=AgendaValue(kind:.task,title:task?.title ?? "",start:stamp)
        value.note=task?.note
        if let date=task?.due {value.due=AgendaStamp(day:date,zone:zone.identifier)}
    }

    init(_ series:AgendaSeries,_ selected:AgendaOccurrence,scope:AgendaScope) {
        self.series=series
        self.selected=selected
        self.space=series.space
        self.scope=series.repeating ? scope:.series
        if self.scope == .series {
            value=series.segments.first?.value ?? selected.value
        } else {
            value=selected.value
            value.rule=nil
            if scope == .future,let part=series.segments.last(where:{$0.index<=selected.index}) {
                value.rule=part.value.rule
                if let count=part.value.rule?.count {value.rule?.count=max(1,count-selected.index+part.index)}
            }
        }
    }

    var command:AgendaCommand {
        var result=AgendaCommand.set(value,id:series?.id ?? existing?.id ?? id,space:space,version:series?.version ?? 0,
            scope:scope,at:selected,task:existing)
        result.existingTask?.source=confirmedSource
        if usingSuggestedDate,let suggestedDeadline,value.due==suggestedDeadline {
            result.existingTask?.suggestion=dateProof
        }
        return result
    }
    var editableRepeat:Bool {
        scope != .once && existing==nil && (value.kind != .task || series==nil || series?.repeating==true)
    }
    var canChangeProject:Bool {existing==nil && series==nil}
    var title:String {
        if proposedMove {return "Review move"}
        if series==nil {return existing==nil ? "New entry":"Schedule task"}
        if scope == .once {return "This date"}
        if scope == .future {return "This and future dates"}
        return series?.repeating==true ? "Whole series":"Edit entry"
    }

    mutating func move(to day:String,zone:TimeZone) {
        if value.start.minute==nil {
            value.start.day=day
        } else if let date=value.start.instant(adjustGap:true),let source=value.start.timeZone {
            var wall=AgendaStamp(date,zone:zone)
            wall.day=day
            wall.late=nil
            if let new=wall.instant() {value.start=AgendaStamp(new,zone:source)}
            else {value.start=wall}
        }
        proposedMove=true
    }

    // A split never moves a deadline or finishes a task. Keep its identity,
    // attach a separate time block and leave both changes visible for review.
    func splitCommand(after minutes:Int,resume:Date)->[AgendaCommand]? {
        guard let series,!series.repeating,!value.fixed,value.start.minute != nil,
              !value.private,value.source==nil,minutes>0,minutes<value.minutes,
              let start=value.start.instant(),let zone=value.start.timeZone,
              resume>=start.addingTimeInterval(Double(minutes)*60),selected?.state == .open else {return nil}
        var first=value,continuation=value
        first.minutes=minutes
        continuation.kind = .session
        continuation.start=AgendaStamp(resume,zone:zone)
        continuation.minutes-=minutes
        continuation.estimate=continuation.minutes
        continuation.task=value.kind == .task ? series.id:value.task
        continuation.parent=nil
        return [.set(first,id:series.id,space:space,version:series.version),.set(continuation,space:space)]
    }
}

extension AgendaOccurrence {
    func clock(in zone:TimeZone,locale:Locale = .current)->String {
        if value.start.minute==nil {return String(localized:"All day",locale:locale)}
        let format=Date.FormatStyle.dateTime.hour().minute()
        let same=Calendar.agenda(zone).isDate(when,inSameDayAs:end)
        let until=same ? end.agendaText(format,in:zone,locale:locale):end.agendaText(format.day().month(.abbreviated),in:zone,locale:locale)
        return when.agendaText(format,in:zone,locale:locale)+" – "+until
    }
    var recurrenceNote:String? {
        if exception {return "Changed from "+original.day}
        if let rule=value.rule {return rule.frequency.rawValue.capitalized}
        return nil
    }
}
