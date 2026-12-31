import SwiftUI

extension AccountPreferences {
    // Older accounts used English replies even with a translated interface.
    var replies:Self {replyRegion(system:.current)}
    func replyRegion(system:Locale)->Self {
        var result=self
        let code=responseLanguage=="system" ? system.language.languageCode?.identifier:responseLanguage
        result.systemLanguage=false
        if let code,["en","fr","ar"].contains(code) {result.language=code}
        else {result.language="en"}
        return result
    }
}

extension AccountDetails {
    var supportsReplies:Bool {
        Set(responseLanguages ?? []).isSuperset(of:["en","fr","ar"])
    }
}

extension AskIntent {
    // Only whole examples and explicit read-only searches are recognized here.
    // Never infer an action from a translated fragment or a passage in a note.
    static let prompts:[String:[(String,AskIntent)]]=[
        "fr":[
            ("Que faire avant ma réunion ?",.gap),
            ("Retrouve mon idée de mercredi dernier.",.date(3)),
            ("Reporter à demain le travail en cours.",.tomorrow),
            ("Continuons mon projet de recherche.",.resume("projet de recherche")),
            ("Suivre mes candidatures envoyées.",.applications),
            ("Préparer cette note pour étudier hors ligne.",.prepare),
            ("Proposer une modification de cette note.",.edit)
        ],
        "ar":[
            ("ماذا أفعل قبل اجتماعي؟",.gap),
            ("ذكّرني بفكرتي يوم الأربعاء الماضي.",.date(3)),
            ("اقترح نقل العمل غير المكتمل إلى الغد.",.tomorrow),
            ("لنتابع مشروع البحث.",.resume("مشروع البحث")),
            ("تتبّع طلبات التقديم التي أرسلتها.",.applications),
            ("جهّز هذه الملاحظة للدراسة دون اتصال.",.prepare),
            ("اقترح تعديلاً على هذه الملاحظة.",.edit)
        ]
    ]
    static func requests(in language:String)->[String] {
        prompts[language]?.map(\.0) ?? (examples+["Prepare this note for offline study.","Suggest an edit to this note."])
    }
    static func translatedExample(_ request:String)->AskIntent? {
        for list in prompts.values {
            if let example=list.first(where:{$0.0.caseInsensitiveCompare(request) == .orderedSame}) {
                return example.1
            }
        }
        return nil
    }
}

extension GapOffer {
    func reply(in region:AccountPreferences)->String {
        let language=region.replies
        guard language.language != "en" else {return reason}
        guard meeting != nil,minutes>0 else {return language.label(reason)}
        let head=minutes.formatted(.number.locale(language.locale))+" "+language.label("min available before your next commitment, with time set aside for a break.")
        let detail:String
        switch choice {
        case .short(let item):detail=language.label(item.reason)
        case .practice(let card):detail=language.label("The question and its checks are here.")+" "+card.reason
        case .task:detail=language.label("Its linked note is saved and its prerequisites are complete.")
        case nil:detail=language.label("No prepared question or available task fits this gap. Try a shorter item in Spare Five.")
        }
        return head+" "+detail
    }
}

extension AskMatch {
    func reply(in region:AccountPreferences)->String {
        // A device or author name after the separator is user content.
        guard let sep=reason.range(of:" · ") else {return region.replies.label(reason)}
        return region.replies.label(String(reason[..<sep.lowerBound]))+reason[sep.lowerBound...]
    }
}

// Apply direction only to the reply. Controls, passages and titles keep their
// own locale, reading order and original spelling.
struct AskReply:View {
    private let language:AccountPreferences
    private let message:String
    init(_ key:String,in region:AccountPreferences,count:Int?=nil) {
        language=region.replies
        let text=language.label(key)
        if let count {
            message=text.replacingOccurrences(of:"{count}",with:count.formatted(.number.locale(language.locale)))
        } else {message=text}
    }
    var body:some View {
        Text(verbatim:message).environment(\.layoutDirection,language.direction)
    }
}
