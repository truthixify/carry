import Foundation

extension ICalendar {
    enum Titles:String,CaseIterable {
        case busy="Busy only",standard="Public titles",personal="Include private titles"
    }

    struct Export {
        let window:DateInterval
        let zone:TimeZone
        let titles:Titles
        let generated:Date
        init(window:DateInterval,zone:TimeZone,titles:Titles = .busy,generated:Date=Date()) {
            self.window=window;self.zone=zone;self.titles=titles;self.generated=generated
        }

        private func content(_ text:String)->String {
            text.replacingOccurrences(of:"\\",with:"\\\\")
                .replacingOccurrences(of:"\r",with:"").replacingOccurrences(of:"\n",with:"\\n")
                .replacingOccurrences(of:";",with:"\\;").replacingOccurrences(of:",",with:"\\,")
        }

        private func basic(_ stamp:AgendaStamp)->String {
            let date=stamp.day.replacingOccurrences(of:"-",with:"")
            if let minute=stamp.minute {return date+String(format:"T%02d%02d00",minute/60,minute%60)}
            return date
        }
        private func property(_ key:String,_ stamp:AgendaStamp)->String {
            if stamp.minute==nil {return key+";VALUE=DATE:"+basic(stamp)}
            if stamp.zone=="GMT" || stamp.zone=="UTC" {return key+":"+basic(stamp)+"Z"}
            if stamp.late==true,let absolute=stamp.instant() {
                return key+":"+basic(AgendaStamp(absolute,zone:.gmt))+"Z"
            }
            return key+";TZID="+stamp.zone+":"+basic(stamp)
        }
        private func offset(_ n:Int)->String {String(format:"%@%02d%02d",n<0 ? "-":"+",abs(n)/3600,abs(n)/60%60)}
        private func transitions(_ tz:TimeZone)->[String] {
            var lines=["BEGIN:VTIMEZONE","TZID:"+tz.identifier]
            var current=window.start.addingTimeInterval(-370*86400)
            let end=window.end.addingTimeInterval(370*86400)
            var previous=tz.secondsFromGMT(for:current)
            while current<end {
                let name=tz.isDaylightSavingTime(for:current) ? "DAYLIGHT":"STANDARD"
                let next=tz.secondsFromGMT(for:current)
                // A zone transition is specified using its pre-transition clock.
                let wall=AgendaStamp(current.addingTimeInterval(Double(previous)),zone:.gmt)
                lines+=["BEGIN:"+name,"DTSTART:"+basic(wall),"TZOFFSETFROM:"+offset(previous),
                        "TZOFFSETTO:"+offset(next),"END:"+name]
                previous=next
                guard let date=tz.nextDaylightSavingTimeTransition(after:current),date>current else {break}
                current=date
            }
            return lines+["END:VTIMEZONE"]
        }
        private func repeatLine(_ rule:AgendaRule,count:Int)->String {
            var result=["FREQ="+rule.frequency.rawValue.uppercased(),"INTERVAL="+String(rule.interval),"COUNT="+String(count)]
            if !rule.weekdays.isEmpty {result.append("BYDAY="+rule.weekdays.sorted().map{ICalendar.weekdays[$0-1]}.joined(separator:","))}
            if rule.monthEnd==true {result.append("BYMONTHDAY=-1")}
            return "RRULE:"+result.joined(separator:";")
        }

        private func event(_ value:AgendaValue,key:String,version:Int,overrides:[String]=[])->[String] {
            let title=titles == .busy || (value.private && titles != .personal) ? "Busy":value.title
            var lines=["BEGIN:VEVENT","UID:"+ICalendar.digest(key)+"@carry.invalid","SEQUENCE:"+String(version),
                       "DTSTAMP:"+basic(AgendaStamp(generated,zone:.gmt))+"Z","SUMMARY:"+content(title),
                       property("DTSTART",value.start)]
            if let date=value.start.instant(adjustGap:true),let source=value.start.timeZone {
                let end=value.end(from:date,in:source)
                lines.append(property("DTEND",AgendaStamp(end,zone:source,allDay:value.start.minute==nil)))
            }
            if value.private || titles == .busy {lines.append("CLASS:PRIVATE")}
            return lines+overrides+["END:VEVENT"]
        }
        private func encoded(_ lines:[String])->Data {
            var data=Data()
            for line in lines {
                var n=0
                for scalar in line.unicodeScalars {
                    let bytes=String(scalar).utf8
                    if n+bytes.count>75 {data.append(contentsOf:[13,10,32]);n=1}
                    data.append(contentsOf:bytes);n+=bytes.count
                }
                data.append(contentsOf:[13,10])
            }
            return data
        }

        func data(for entries:[AgendaSeries],selected:Set<String>)throws->Data {
            guard window.duration>0,window.duration<=367*86400 else {throw Issue("Select up to one year to export.")}
            var events:[String]=[],zones=Set<String>(),count=0
            for entry in entries where selected.contains(entry.id) && entry.removed != true {
                let matches=entry.occurrences(in:window,zone:zone).sorted{$0.index<$1.index}
                let active=matches.filter{$0.state != .cancelled && $0.state != .skipped}
                guard !active.isEmpty,let first=matches.first,let last=matches.last else {continue}
                count+=active.count
                guard count<=10000 else {throw Issue("Choose fewer events or a shorter date range.")}
                for item in matches {
                    for stamp in [item.value.start,item.original] where stamp.minute != nil {
                        guard let tz=stamp.timeZone,stamp.zone.range(of:"^[a-zA-Z0-9_+./-]+$",options:.regularExpression) != nil
                            else {throw Issue("Check this event’s time zone.")}
                        if stamp.zone != "GMT" && stamp.zone != "UTC" {zones.insert(tz.identifier)}
                    }
                }
                // Clip recurring series to the selected period. Preserve a
                // single edit as RECURRENCE-ID, and never export unrelated dates.
                if let root=entry.segments.first?.value,let rule=root.rule,entry.segments.count==1,
                   matches.count>1,last.index-first.index+1==matches.count,
                   matches.allSatisfy({item in
                       guard let start=item.original.instant(adjustGap:true,displayDayIn:zone) else {return false}
                       return start>=window.start && start<window.end && !item.timeChanged && item.original.late != true
                   }) {
                    var extra=[repeatLine(rule,count:matches.count)]
                    for item in matches where item.state == .skipped || item.state == .cancelled {
                        extra.append(property("EXDATE",item.original))
                    }
                    let master=root.at(first.original)
                    let identity=entry.id+"-"+String(first.index)
                    events+=event(master,key:identity,version:entry.version,overrides:extra)
                    for item in active where item.exception {
                        events+=event(item.value,key:identity,version:entry.version,
                                      overrides:[property("RECURRENCE-ID",item.original)])
                    }
                } else {
                    for item in active {
                        var value=item.value
                        if item.timeChanged,let tz=value.start.timeZone {value.start=AgendaStamp(item.when,zone:tz)}
                        events+=event(value,key:item.id,version:entry.version)
                    }
                }
            }
            guard !events.isEmpty else {throw Issue("Select an active entry in this date range.")}
            var header=["BEGIN:VCALENDAR","VERSION:2.0","PRODID:-//Carry//Calendar//EN","CALSCALE:GREGORIAN"]
            for name in zones.sorted() {if let tz=TimeZone(identifier:name) {header+=transitions(tz)}}
            return encoded(header+events+["END:VCALENDAR"])
        }
    }
}
