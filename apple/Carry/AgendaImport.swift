import Foundation
import CryptoKit

// Only the fields below cross into a notebook. Attachments, alarms, links,
// descriptions and guest lists are never opened, fetched, stored or executed.
enum ICalendar {
    struct Issue:LocalizedError {
        let reason:String
        init(_ reason:String){self.reason=reason}
        var errorDescription:String? {reason}
    }
    static func digest(_ text:String)->String {
        SHA256.hash(data:Data(text.utf8)).map{String(format:"%02x",$0)}.joined()
    }
    struct Field {
        let name,value:String
        var attributes:[String:String]=[:]
        init?(_ line:String) {
            guard let colon=line.firstIndex(of:":") else {return nil}
            let key=line[..<colon].split(separator:";")
            guard let first=key.first else {return nil}
            name=first.uppercased()
            value=String(line[line.index(after:colon)...])
            for item in key.dropFirst() {
                let parts=item.split(separator:"=",maxSplits:1)
                guard parts.count==2 else {continue}
                attributes[parts[0].uppercased()]=String(parts[1]).trimmingCharacters(in:CharacterSet(charactersIn:"\""))
            }
        }
        func stamp(_ raw:String?=nil,in zone:TimeZone,allowFloating:Bool) throws ->AgendaStamp {
            let token=raw ?? value
            let digits=Array(token.utf8)
            let utc=token.hasSuffix("Z")
            let length=digits.count-(utc ? 1:0)
            guard length==8 || length==15,digits.prefix(8).allSatisfy({$0>=48 && $0<=57}) else {
                throw Issue("Check the date and time format.")
            }
            let day=String(token.prefix(4))+"-"+String(token.dropFirst(4).prefix(2))+"-"+String(token.dropFirst(6).prefix(2))
            guard Calendar.civil.fromDay(day) != nil else {throw Issue("Check the calendar date.")}
            if length==8 {
                guard !utc else {throw Issue("An all-day event needs a date.")}
                return AgendaStamp(day:day,zone:zone.identifier)
            }
            guard digits[8]==84,digits[9..<15].allSatisfy({$0>=48 && $0<=57}),
                  let hour=Int(token.dropFirst(9).prefix(2)),let minute=Int(token.dropFirst(11).prefix(2)),
                  hour<24,minute<60,token.dropFirst(13).prefix(2)=="00" else {
                throw Issue("Choose a whole minute for this event.")
            }
            let tz:TimeZone
            if utc {tz = .gmt}
            else if let id=attributes["TZID"],let source=TimeZone(identifier:id) {tz=source}
            else if allowFloating {tz=zone}
            else {throw Issue("Choose a time zone for floating or unrecognized times.")}
            let stamp=AgendaStamp(day:day,zone:tz.identifier,minute:hour*60+minute)
            guard stamp.instant() != nil else {throw Issue("This local time does not exist. Check the clock change.")}
            guard !stamp.ambiguous || allowFloating else {throw Issue("Confirm use of the first repeated hour before importing.")}
            return stamp
        }
    }

    struct Event {
        let uid:String
        let sequence:Int
        let title:String
        let start:AgendaStamp?
        let duration:Int?
        let rule:AgendaRule?
        let exclusion:[AgendaStamp]
        let occurrence:AgendaStamp?
        let future:Bool
        let cancelled:Bool
        let fingerprint:String

        init(_ fields:[Field],zone:TimeZone,allowFloating:Bool,calendarCancelled:Bool)throws {
            func field(_ name:String)->Field? {fields.first{$0.name==name}}
            for key in ["UID","DTSTART","DTEND","SUMMARY","RRULE","RECURRENCE-ID","SEQUENCE","DURATION"] {
                if fields.lazy.filter({$0.name==key}).count>1 {throw Issue("An event contains duplicate fields.")}
            }
            guard let id=field("UID")?.value,!id.isEmpty,id.utf8.count<=2048 else {
                throw Issue("An event has no stable identifier.")
            }
            uid=ICalendar.digest(id)
            guard let version=Int(field("SEQUENCE")?.value ?? "0"),(0...Int(Int32.max)).contains(version)
                else {throw Issue("Invalid event version.")}
            sequence=version
            cancelled=calendarCancelled || field("STATUS")?.value.uppercased()=="CANCELLED"
            let text=ICalendar.text(field("SUMMARY")?.value ?? "")
            title=text.isEmpty ? "Busy":text
            occurrence=try field("RECURRENCE-ID")?.stamp(in:zone,allowFloating:allowFloating)
            future=field("RECURRENCE-ID")?.attributes["RANGE"]?.uppercased()=="THISANDFUTURE"
            start=try field("DTSTART")?.stamp(in:zone,allowFloating:allowFloating)
            if !cancelled && start==nil {throw Issue("An event is missing its start time.")}
            if field("RDATE") != nil || field("EXRULE") != nil {throw Issue("Additional repeat dates need individual review.")}
            if field("DURATION") != nil && field("DTEND") != nil {throw Issue("Use one duration or end time.")}
            if let start,let until=try field("DTEND")?.stamp(in:zone,allowFloating:allowFloating),
               let from=start.instant(),let end=until.instant() {
                guard (start.minute==nil)==(until.minute==nil) else {throw Issue("Check the end of this all-day event.")}
                if start.minute==nil {
                    let days=Calendar.agenda(zone).dateComponents([.day],from:from,to:end).day ?? 0
                    duration=days*1440
                } else {duration=Int(end.timeIntervalSince(from)/60)}
            } else if let length=field("DURATION")?.value {duration=try ICalendar.minutes(length)}
            else {duration=start?.minute==nil ? 1440:nil}
            if let duration,!(1...10080).contains(duration) {throw Issue("Check this event’s duration. Carry supports up to a week.")}
            if let raw=field("RRULE")?.value,let first=start {
                rule=try ICalendar.rule(raw,anchor:first,zone:zone)
            } else {rule=nil}
            var skipped:[AgendaStamp]=[]
            for line in fields where line.name=="EXDATE" {
                for raw in line.value.split(separator:",") {
                    guard skipped.count<500 else {throw Issue("Too many exceptions in one series.")}
                    skipped.append(try line.stamp(String(raw),in:zone,allowFloating:allowFloating))
                }
            }
            exclusion=skipped
            let content=fields.filter{["DTSTART","DTEND","DURATION","SUMMARY","SEQUENCE","RECURRENCE-ID","RRULE","EXDATE","STATUS"].contains($0.name)}.map{f in
                f.name+";"+(f.attributes["TZID"] ?? "")+";"+(f.attributes["RANGE"] ?? "")+":"+f.value
            }
            fingerprint=ICalendar.digest(content.sorted().joined(separator:"\n")+(cancelled ? "\nCANCEL":""))
        }
    }
    struct File {
        let suggestedName:String
        let events:[Event]
        let notices:[String]
        let protectedIDs:Set<String>
        var requiresZone:Bool {notices.contains{$0.contains("time zone") || $0.contains("first repeated hour")}}
        init(data:Data,zone:TimeZone,allowFloating:Bool=false)throws {
            guard !data.isEmpty,data.count<=2_000_000,let source=String(data:data,encoding:.utf8) else {
                throw Issue("Choose a UTF-8 calendar file up to 2 MB.")
            }
            let unfolded=source.replacingOccurrences(of:"\r\n",with:"\n")
                .replacingOccurrences(of:"\n ",with:"").replacingOccurrences(of:"\n\t",with:"")
                .trimmingCharacters(in:CharacterSet(charactersIn:"\u{feff}\n\r "))
            var stack:[String]=[],entries:[Event]=[],warnings:[String]=[],fields:[Field]=[]
            var name="",calendarCancelled=false,number=0,completed=false,ignored=Set<String>()
            for raw in unfolded.split(whereSeparator:\.isNewline) {
                guard raw.utf8.count<=16384 else {throw Issue("An entry is too large to inspect.")}
                guard let field=Field(String(raw)) else {throw Issue("Check the calendar format.")}
                if field.name=="BEGIN" {
                    guard !completed,stack.count<12,!stack.isEmpty || field.value=="VCALENDAR" else {throw Issue("Choose a single calendar.")}
                    stack.append(field.value)
                    if stack==["VCALENDAR","VEVENT"] {fields=[];number+=1}
                    guard number<=500 else {throw Issue("Choose a calendar with 500 events or fewer.")}
                } else if field.name=="END" {
                    guard stack.last==field.value else {throw Issue("The calendar ends unexpectedly.")}
                    if stack==["VCALENDAR","VEVENT"] {
                        do {
                            entries.append(try Event(fields,zone:zone,allowFloating:allowFloating,calendarCancelled:calendarCancelled))
                        } catch {
                            warnings.append("Event \(number) · "+error.localizedDescription)
                            if let id=fields.first(where:{$0.name=="UID"}) {ignored.insert(ICalendar.digest(id.value))}
                        }
                    }
                    stack.removeLast()
                    if stack.isEmpty {completed=true}
                } else if stack==["VCALENDAR"] {
                    if field.name=="X-WR-CALNAME" || field.name=="NAME" {name=ICalendar.text(field.value)}
                    if field.name=="METHOD" {calendarCancelled=field.value.uppercased()=="CANCEL"}
                } else if stack==["VCALENDAR","VEVENT"] {fields.append(field)}
            }
            guard completed,number>0,stack.isEmpty else {throw Issue("This file needs a complete calendar with events.")}
            suggestedName=String((name.isEmpty ? "Timetable":name).prefix(120))
            events=entries.filter{!ignored.contains($0.uid)}
            notices=warnings
            protectedIDs=ignored
        }
    }

    static func text(_ raw:String)->String {
        var value="",escape=false
        for char in raw {
            if escape {value.append(char=="N" || char=="n" ? " ":char);escape=false}
            else if char=="\\" {escape=true}
            else if !char.isNewline && char.unicodeScalars.allSatisfy({!CharacterSet.controlCharacters.contains($0)}) {value.append(char)}
        }
        return String(value.prefix(240)).trimmingCharacters(in:.whitespacesAndNewlines)
    }
    static func minutes(_ raw:String)throws->Int {
        var number="",time=false,total=0
        guard raw.hasPrefix("P") else {throw Issue("Unsupported duration.")}
        for ch in raw.dropFirst() {
            if ch=="T",!time {time=true;continue}
            if ch.isNumber {number.append(ch);continue}
            guard let value=Int(number),value<=10080 else {throw Issue("Check the duration.")}
            switch ch {
            case "W" where !time:total+=value*10080
            case "D" where !time:total+=value*1440
            case "H" where time:total+=value*60
            case "M" where time:total+=value
            case "S" where time && value==0:break
            default:throw Issue("Unsupported duration.")
            }
            number=""
        }
        guard number.isEmpty,total>0 else {throw Issue("Check the duration.")}
        return total
    }
    static let weekdays=["MO","TU","WE","TH","FR","SA","SU"]
    static func rule(_ raw:String,anchor:AgendaStamp,zone:TimeZone)throws->AgendaRule {
        var parts:[String:String]=[:]
        for word in raw.uppercased().split(separator:";") {
            let pair=word.split(separator:"=")
            guard pair.count==2,parts[String(pair[0])]==nil else {throw Issue("Check the repeat pattern.")}
            parts[String(pair[0])]=String(pair[1])
        }
        guard Set(parts.keys).isSubset(of:["FREQ","INTERVAL","BYDAY","COUNT","UNTIL","BYMONTHDAY","WKST"]),
              let frequency=AgendaRule.Frequency(rawValue:(parts["FREQ"] ?? "").lowercased()),
              let interval=Int(parts["INTERVAL"] ?? "1"),(1...100).contains(interval),
              parts["WKST"]==nil || parts["WKST"]=="MO" || interval==1 else {
            throw Issue("This repeat pattern needs review in the original calendar.")
        }
        var rule=AgendaRule(frequency:frequency,interval:interval)
        if let raw=parts["COUNT"] {
            guard let count=Int(raw),(1...10000).contains(count),parts["UNTIL"]==nil else {throw Issue("Check the end of this series.")}
            rule.count=count
        }
        if let until=parts["UNTIL"] {
            guard let field=Field("UNTIL:"+until) else {throw Issue("Check the final occurrence.")}
            let stamp=try field.stamp(in:anchor.timeZone ?? zone,allowFloating:true)
            var day=stamp.day
            if let end=stamp.instant(),stamp.minute != nil,let tz=anchor.timeZone {
                let cal=Calendar.agenda(tz)
                day=cal.dayKey(end)
                if let minute=anchor.minute,let lastMinute=AgendaStamp(end,zone:tz).minute,lastMinute<minute {
                    day=cal.move(day,by:-1) ?? day
                }
            }
            rule.until=day
        }
        if let entries=parts["BYDAY"] {
            guard frequency == .weekly else {throw Issue("Only weekly day lists are supported.")}
            for name in entries.split(separator:",") {
                guard let index=weekdays.firstIndex(of:String(name)) else {throw Issue("Check the weekday list.")}
                rule.weekdays.append(index+1)
            }
        }
        if let monthDay=parts["BYMONTHDAY"] {
            guard frequency == .monthly,monthDay=="-1" else {throw Issue("This monthly rule needs review.")}
            rule.monthEnd=true
        }
        if frequency == .monthly,rule.monthEnd != true,(Int(anchor.day.suffix(2)) ?? 0)>28 {
            throw Issue("Choose a month-end rule or individual dates for this series.")
        }
        let value=AgendaValue(kind:.class,title:"Timetable",start:anchor,rule:rule,private:true)
        if let problem=value.problem {throw Issue(problem)}
        return rule
    }
}
