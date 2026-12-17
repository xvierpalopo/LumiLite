import Foundation

/// Settings › General › Setup guide: `Set up` (connect accounts) and `Tour` (walk through the island again).
/// Each step can point at a real page; the tour view opens that page so the user sees it live behind the card.
public struct SetupTourStep: Identifiable, Equatable, Sendable {
    public let id: String
    public let symbol: String
    public let title: String
    public let titleID: String
    public let body: String
    public let bodyID: String
    /// Page to open while this step shows (nil = stay where we are).
    public let page: LumiPage?
    /// Lumi Lite-only feature (shown with a small "Lumi Lite" tag).
    public let isLumiLiteExtra: Bool

    public func title(isID: Bool) -> String { isID ? titleID : title }
    public func body(isID: Bool) -> String { isID ? bodyID : body }
}

public enum SetupTour {
    public static let steps: [SetupTourStep] = [
        .init(id: "welcome", symbol: "sparkles",
              title: "Hi, this is your island", titleID: "Hai, ini island-mu",
              body: "Lumi lives in the notch. A quick tour of how to use it and every page.",
              bodyID: "Lumi tinggal di notch. Tur singkat cara memakainya dan semua halamannya.",
              page: nil, isLumiLiteExtra: false),
        .init(id: "open", symbol: "cursorarrow.click",
              title: "Click to open, drag to move", titleID: "Klik untuk buka, seret untuk pindah",
              body: "Click the pill to open the card. Drag the pill or the card's header to move it; Settings › Resting pill › Reset puts it back.",
              bodyID: "Klik pil untuk membuka kartu. Seret pil atau header kartu untuk memindahkannya; Pengaturan › Pil diam › Reset mengembalikannya.",
              page: nil, isLumiLiteExtra: false),
        .init(id: "dock", symbol: "rectangle.dock",
              title: "Dock it on any edge", titleID: "Tempel di sisi mana saja",
              body: "Drop it near the top, bottom, left or right edge and it snaps there magnetically. Drop it anywhere else and it floats.",
              bodyID: "Lepas di dekat sisi atas, bawah, kiri, atau kanan dan ia menempel secara magnetis. Lepas di tempat lain dan ia melayang.",
              page: nil, isLumiLiteExtra: true),
        .init(id: "peek", symbol: "eye",
              title: "Hover to peek", titleID: "Hover untuk mengintip",
              body: "Rest the cursor on the pill for a moment to peek without opening. Turn it off in Resting pill › Hover peek.",
              bodyID: "Diamkan kursor di pil sebentar untuk mengintip tanpa membuka. Matikan di Pil diam › Intip saat hover.",
              page: nil, isLumiLiteExtra: true),
        .init(id: "today", symbol: "house.fill",
              title: "Today", titleID: "Hari ini",
              body: "Your day at a glance: classes, what's due, the timer, weather and what's playing. Switch pages from the dock at the bottom.",
              bodyID: "Harimu sekilas: kelas, tenggat, timer, cuaca, dan lagu yang diputar. Ganti halaman lewat dock di bawah.",
              page: .today, isLumiLiteExtra: false),
        .init(id: "campus", symbol: "graduationcap.fill",
              title: "Campus", titleID: "Kampus",
              body: "Classes, deadlines, exams and inbox. Sign in once through your campus SSO and Lumi syncs everything in one go: UI (every faculty, Fasilkom SIBANGKU), UGM and ITB.",
              bodyID: "Kelas, tenggat, ujian, dan inbox. Masuk sekali lewat SSO kampus dan Lumi menyinkronkan semuanya sekaligus: UI (semua fakultas, Fasilkom SIBANGKU), UGM, dan ITB.",
              page: .deadlines, isLumiLiteExtra: false),
        .init(id: "focus", symbol: "scope",
              title: "Focus", titleID: "Fokus",
              body: "To-do, Timer, Study, Notes and Clipboard. Alerts go quiet while you focus.",
              bodyID: "To-do, Timer, Study, Notes, dan Clipboard. Alert senyap selama kamu fokus.",
              page: .timer, isLumiLiteExtra: false),
        .init(id: "people", symbol: "person.2.fill",
              title: "People", titleID: "Teman",
              body: "Friends, groups, study ranks and your profile. Chats are end-to-end encrypted.",
              bodyID: "Teman, grup, peringkat belajar, dan profilmu. Chat terenkripsi end-to-end.",
              page: .friends, isLumiLiteExtra: false),
        .init(id: "weather", symbol: "cloud.sun.rain.fill",
              title: "Weather that warns you", titleID: "Cuaca yang mengingatkan",
              body: "With Weather alerts on, Lumi combines BMKG with six Open-Meteo models and tells you before rain arrives.",
              bodyID: "Dengan Peringatan cuaca aktif, Lumi menggabungkan BMKG dengan enam model Open-Meteo dan memberi tahu sebelum hujan datang.",
              page: .weather, isLumiLiteExtra: true),
        .init(id: "settings", symbol: "gearshape.fill",
              title: "Make it yours", titleID: "Atur sesukamu",
              body: "Settings has five sections: General, Appearance, Sound and calls, Pages and Privacy. Search finds any setting.",
              bodyID: "Pengaturan punya lima bagian: Umum, Tampilan, Suara dan panggilan, Halaman, dan Privasi. Pencarian menemukan pengaturan apa pun.",
              page: .settings, isLumiLiteExtra: false)
    ]
}

/// Tour state machine. Pure, so the view only renders it.
public struct SetupTourProgress: Equatable, Sendable {
    public private(set) var index: Int
    public let count: Int

    public init(count: Int = SetupTour.steps.count, index: Int = 0) {
        self.count = max(count, 1)
        self.index = min(max(index, 0), self.count - 1)
    }

    public var isFirst: Bool { index == 0 }
    public var isLast: Bool { index == count - 1 }
    public var step: SetupTourStep { SetupTour.steps[min(index, SetupTour.steps.count - 1)] }

    public mutating func next() { index = min(index + 1, count - 1) }
    public mutating func back() { index = max(index - 1, 0) }
}

/// Remembers that the tour was finished once (stored apart from LumiSettings so it never syncs).
public enum SetupTourRecord {
    public static let completedKey = "lumilite.setupTour.completed.v1"

    public static func isCompleted(_ defaults: UserDefaults = .standard) -> Bool {
        defaults.bool(forKey: completedKey)
    }

    public static func markCompleted(_ defaults: UserDefaults = .standard) {
        defaults.set(true, forKey: completedKey)
    }
}
