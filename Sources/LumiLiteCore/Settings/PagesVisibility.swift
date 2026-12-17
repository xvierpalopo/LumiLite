import Foundation

/// Settings › Pages for Campus, 1:1 with Lumi: Classes, Due, Exams and Inbox each have a toggle
/// (Grades and Forum are Lumi Lite extras). They are stored in the existing `hiddenPages` list, so no new key:
/// hiding both Classes and Due hides the whole Campus dock page (unchanged `isPageVisible` rule).
public extension CampusSubPage {
    var hiddenPagesKey: String {
        switch self {
        case .classes: return LumiPage.classes.rawValue
        case .due: return LumiPage.deadlines.rawValue
        case .exams: return "exams"
        case .inbox: return "inbox"
        case .grades: return "grades"
        case .forum: return "forum"
        }
    }

    var isLumiLiteExtra: Bool { self == .grades || self == .forum }

    /// Offered for this campus and not hidden by the user.
    static func visiblePages(campus: CampusProfile, uiFacultyMode: UIFacultyMode, hiddenPages: [String]) -> [CampusSubPage] {
        visiblePages(campus: campus, uiFacultyMode: uiFacultyMode).filter { !hiddenPages.contains($0.hiddenPagesKey) }
    }
}

public extension LumiSettings {
    func isCampusSubPageVisible(_ page: CampusSubPage) -> Bool {
        !hiddenPages.contains(page.hiddenPagesKey)
    }

    mutating func setCampusSubPage(_ page: CampusSubPage, visible: Bool) {
        let key = page.hiddenPagesKey
        if visible {
            hiddenPages.removeAll { $0 == key }
        } else if !hiddenPages.contains(key) {
            hiddenPages.append(key)
        }
    }
}
