import Foundation

enum ExerciseRule:String,Codable,CaseIterable {
    case exact,ignoreCase
    var label:String {
        switch self {
        case .exact:return "Exact text"
        case .ignoreCase:return "Ignore capitalization"
        }
    }
    func matches(_ actual:String,_ expected:String)->Bool {
        func trim(_ text:String)->String {text.trimmingCharacters(in:.whitespacesAndNewlines)}
        let input=trim(actual),target=trim(expected)
        guard !input.isEmpty,!target.isEmpty else {return false}
        switch self {
        case .exact:return input==target
        case .ignoreCase:
            let locale=Locale(identifier:"en_US_POSIX")
            return input.compare(target,options:.caseInsensitive,locale:locale) == .orderedSame
        }
    }
}

struct ExerciseCheck:Codable,Equatable {
    let rule:ExerciseRule
    let matched:Bool
    let checked:Date
    var label:String {matched ? "Matches the saved answer":"Different from the saved answer"}
    var result:ShortTurn.Result {matched ? .recalled:.missed}
}

extension ShortTurn {
    @discardableResult
    mutating func revealAnswer(at date:Date=Date())->Bool {
        guard item.valid,item.format.practice,!revealed,result == .ready,
              let expected=item.expected,!response.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty,
              response.utf16.count<=6000 else {return false}
        if let rule=item.rule {
            check=ExerciseCheck(rule:rule,matched:rule.matches(response,expected),checked:date)
        }
        revealed=true
        return true
    }
    var checkedAnswer:ExerciseCheck? {
        guard item.format.practice,revealed,let check,check.rule==item.rule,
              let expected=item.expected,check.matched==check.rule.matches(response,expected) else {return nil}
        return check
    }
}

extension Notebook {
    func lastExercise(in pack:StudyPack)->ShortTurn? {
        guard let current=self.pack(pack.id),current.state != .removed,
              pack.hasAccess(self),let item=current.exercise,item==pack.exercise,item.visible(in:self),
              spare.valid(for:account) else {return nil}
        for run in spare.runs where run.packID==pack.id && run.finished != nil {
            if let answer=run.turns.first(where:{$0.item==item && $0.revealed && [.recalled,.missed].contains($0.result)}) {
                return answer
            }
        }
        return nil
    }
}
