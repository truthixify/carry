import Foundation
import SwiftUI

struct SavedRegion:Codable,Equatable {
    let version:Int
    let values:AccountPreferences
}

extension AccountPreferences {
    static func device(name:String="",zone:TimeZone = .current)->Self {
        let first=Calendar.current.firstWeekday
        return .init(displayName:name,language:"en",zone:zone.identifier,
                     weekStarts:first==1 ? "Sunday":first==7 ? "Saturday":"Monday",
                     dateFormat:"medium",systemLanguage:true,clock:"system",transcription:"en")
    }
    var locale:Locale {
        let base:Locale
        if systemLanguage==true {base = .current}
        else {
            // An explicit language needs a complete locale. Retaining the
            // device’s region can turn a French decimal comma into a point.
            switch language {
            case "fr":base=Locale(identifier:"fr_FR")
            case "ar":base=Locale(identifier:"ar_EG")
            default:base=Locale(identifier:language)
            }
        }
        var parts=Locale.Components(locale:base)
        if clock=="h12" {parts.hourCycle = .oneToTwelve}
        if clock=="h23" {parts.hourCycle = .zeroToTwentyThree}
        return Locale(components:parts)
    }
    private var strings:Bundle {
        let language=locale.language.languageCode?.identifier ?? "en"
        let catalog=["ar","fr","en"].contains(language) ? language:"en"
        let app=Bundle(for:Service.self)
        if let path=app.path(forResource:catalog,ofType:"lproj"),let local=Bundle(path:path) {return local}
        return app
    }
    func label(_ key:String)->String {
        strings.localizedString(forKey:key,value:key,table:nil)
    }
    func pending(_ count:Int)->String {
        let format=strings.localizedString(forKey:"pendingDecisions",value:"%lld pending",table:nil)
        return String(format:format,locale:locale,arguments:[Int64(count)])
    }
    func strokeCount(_ count:Int)->String {
        let fallback=count==1 ? "%lld stroke":"%lld strokes"
        let format=strings.localizedString(forKey:"strokeCount",value:fallback,table:nil)
        return String(format:format,locale:locale,arguments:[Int64(count)])
    }
    var direction:LayoutDirection {
        locale.language.characterDirection == .rightToLeft ? .rightToLeft:.leftToRight
    }
    var timeZone:TimeZone {TimeZone(identifier:zone) ?? .current}
    var firstWeekday:Int {weekStarts=="Sunday" ? 1:weekStarts=="Saturday" ? 7:2}
    var calendar:Calendar {
        var calendar=Calendar.agenda(timeZone)
        calendar.locale=locale
        calendar.firstWeekday=firstWeekday
        return calendar
    }
    var weekLabel:String {calendar.standaloneWeekdaySymbols[firstWeekday-1]}
    var zoneLabel:String {
        let area=zone.replacingOccurrences(of:"_",with:" ")
        guard let name=timeZone.localizedName(for:.generic,locale:locale),name != area else {return area}
        return area+" · "+name
    }
    func date(_ date:Date,in zone:TimeZone?=nil,weekday:Bool=false)->String {
        var format:Date.FormatStyle
        switch dateFormat {
        case "short":format = .dateTime.year().month(.twoDigits).day(.twoDigits)
        case "long":format = .dateTime.year().month(.wide).day()
        default:format = .dateTime.year().month(.abbreviated).day()
        }
        if weekday {format=format.weekday(dateFormat=="long" ? .wide:.abbreviated)}
        return date.agendaText(format,in:zone ?? timeZone,locale:locale)
    }
    // A register day and a dated printout do not represent instants. Never
    // move them across midnight when the viewer changes time zone.
    func dayLabel(_ key:String)->String {
        let calendar=Calendar.agenda(.gmt)
        guard let day=calendar.fromDay(key),calendar.dayKey(day)==key else {return key}
        return date(day,in:.gmt)
    }
    func time(_ date:Date,in zone:TimeZone?=nil)->String {
        date.agendaText(.dateTime.hour().minute(),in:zone ?? timeZone,locale:locale)
    }
}

extension Notebook {
    var region:AccountPreferences {
        if let account {return account.library?.profile?.values ?? .device(name:account.name)}
        return guestRegion ?? .device()
    }
}

// Numeric fields alone cross this boundary. The rules engine, exports and
// stored cells use decimal points and ASCII digits without grouping.
enum RegionalNumber {
    static func canonical(_ text:String,locale:Locale)->String {
        let separator=locale.decimalSeparator ?? "."
        var output=""
        for char in text {
            if char.unicodeScalars.count==1,let scalar=char.unicodeScalars.first,
               scalar.properties.generalCategory == .decimalNumber,let n=char.wholeNumberValue {
                output.append(String(n))
            } else if String(char)==separator || char=="٫" {
                output.append(".")
            } else if char=="−" {
                output.append("-")
            } else {
                // Keep invalid or ambiguous characters. Validation must reject
                // the whole value, never truncate or discard a grouping mark.
                output.append(char)
            }
        }
        return output
    }

    static func editing(_ raw:String,locale:Locale)->String {
        let point=locale.decimalSeparator ?? "."
        return raw.replacingOccurrences(of:".",with:point)
    }

    static func display(_ raw:String,unit:String="",locale:Locale,minimumDigits:Int=0)->String {
        guard raw.range(of:#"^-?[0-9]{1,12}(?:\.[0-9]{1,4})?$"#,options:.regularExpression) != nil else {
            return raw+(unit.isEmpty ? "":" "+unit)
        }
        let parts=raw.split(separator:".")
        let digits=max(parts.count==2 ? parts[1].count:0,min(4,minimumDigits))
        let value=NSDecimalNumber(string:raw,locale:Locale(identifier:"en_US_POSIX"))
        let formatter=NumberFormatter()
        formatter.locale=locale
        let currency=unit.count==3 && Locale.commonISOCurrencyCodes.contains(unit)
        formatter.numberStyle=currency ? .currencyISOCode:.decimal
        if currency {formatter.currencyCode=unit}
        let precision=currency ? max(digits,formatter.minimumFractionDigits):digits
        formatter.maximumFractionDigits=precision
        formatter.minimumFractionDigits=precision
        guard let text=formatter.string(from:value) else {return raw+(unit.isEmpty ? "":" "+unit)}
        return text+(currency || unit.isEmpty ? "":" "+unit)
    }
}
