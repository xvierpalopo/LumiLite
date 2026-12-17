import Foundation

// Lumi Settings structure (`cL`, audit §4.1): 5 coloured sidebar categories holding 14 card groups.
// This file is the single source for the sidebar, group headers/hints and the search index.
// Lumi Lite extras (➕) live inside the matching Lumi group/category and are flagged `isLumiLiteExtra`.

public enum SettingsCategoryID: String, CaseIterable, Identifiable, Sendable {
    case general
    case appearance
    case soundAndCalls
    case pages
    case privacy

    public var id: String { rawValue }
}

public enum SettingsGroupID: String, CaseIterable, Identifiable, Sendable {
    // General
    case general, experiments, updates
    // Appearance
    case appearance, restingPill, systemPopups, size, motion
    // Sound and calls
    case sound, calls
    // Pages
    case pages
    // Privacy
    case studyAndFocus, chatPrivacy, clipboardPrivacy

    public var id: String { rawValue }
}

public struct SettingsCategory: Identifiable, Sendable, Equatable {
    public let id: SettingsCategoryID
    public let title: String
    public let titleID: String
    public let colorHex: String
    public let symbol: String
    public let groups: [SettingsGroupID]

    public func title(isID: Bool) -> String { isID ? titleID : title }
}

public struct SettingsGroup: Identifiable, Sendable, Equatable {
    public let id: SettingsGroupID
    public let category: SettingsCategoryID
    public let title: String
    public let titleID: String
    public let hint: String
    public let hintID: String
    /// Lumi v1.0.5 renders Experiments as `false`: it exists but is never shown.
    public let isHidden: Bool

    public func title(isID: Bool) -> String { isID ? titleID : title }
    public func hint(isID: Bool) -> String { isID ? hintID : hint }
}

public struct SettingsItem: Identifiable, Sendable, Equatable {
    public let id: String
    public let group: SettingsGroupID
    public let title: String
    public let titleID: String
    public let detail: String
    public let detailID: String
    public let keywords: String
    public let isLumiLiteExtra: Bool

    public init(
        _ id: String,
        _ group: SettingsGroupID,
        _ title: String,
        id titleID: String,
        detail: String = "",
        detailID: String = "",
        keywords: String = "",
        extra: Bool = false
    ) {
        self.id = id
        self.group = group
        self.title = title
        self.titleID = titleID
        self.detail = detail
        self.detailID = detailID
        self.keywords = keywords
        self.isLumiLiteExtra = extra
    }

    public func title(isID: Bool) -> String { isID ? titleID : title }
    public func detail(isID: Bool) -> String { (isID && !detailID.isEmpty) ? detailID : detail }

    var searchText: String {
        [title, titleID, detail, detailID, keywords].joined(separator: " ").lowercased()
    }
}

public enum SettingsCatalog {
    /// Minimum sidebar width (pt) so all 5 EN/ID category labels stay on one line without mid-word breaks.
    public static let recommendedSidebarWidth: Double = 132

    public static let categories: [SettingsCategory] = [
        .init(id: .general, title: "General", titleID: "Umum", colorHex: "#8e8e93", symbol: "gearshape.fill",
              groups: [.general, .experiments, .updates]),
        .init(id: .appearance, title: "Appearance", titleID: "Tampilan", colorHex: "#0a84ff", symbol: "paintbrush.fill",
              groups: [.appearance, .restingPill, .systemPopups, .size, .motion]),
        .init(id: .soundAndCalls, title: "Sound and calls", titleID: "Suara dan panggilan", colorHex: "#ff453a", symbol: "speaker.wave.2.fill",
              groups: [.sound, .calls]),
        .init(id: .pages, title: "Pages", titleID: "Halaman", colorHex: "#ff9f0a", symbol: "square.grid.2x2.fill",
              groups: [.pages]),
        .init(id: .privacy, title: "Privacy", titleID: "Privasi", colorHex: "#30d158", symbol: "hand.raised.fill",
              groups: [.studyAndFocus, .chatPrivacy, .clipboardPrivacy])
    ]

    public static let groups: [SettingsGroup] = [
        .init(id: .general, category: .general, title: "General", titleID: "Umum",
              hint: "Startup, setup guide, Lumi and weather", hintID: "Startup, panduan, Lumi, dan cuaca", isHidden: false),
        .init(id: .experiments, category: .general, title: "Experiments", titleID: "Eksperimen",
              hint: "Features still being tested", hintID: "Fitur yang masih diuji", isHidden: true),
        .init(id: .updates, category: .general, title: "Updates", titleID: "Pembaruan",
              hint: "Check for a new version", hintID: "Cek versi baru", isHidden: false),
        .init(id: .appearance, category: .appearance, title: "Appearance", titleID: "Tampilan",
              hint: "Theme and accent colour", hintID: "Tema dan warna aksen", isHidden: false),
        .init(id: .restingPill, category: .appearance, title: "Resting pill", titleID: "Pil diam",
              hint: "What it shows, its equalizer and where it sits", hintID: "Isi pil, equalizer, dan posisinya", isHidden: false),
        .init(id: .systemPopups, category: .appearance, title: "System pop-ups", titleID: "Pop-up sistem",
              hint: "Volume, brightness, Caps Lock and charging", hintID: "Volume, kecerahan, Caps Lock, dan pengisian", isHidden: false),
        .init(id: .size, category: .appearance, title: "Size", titleID: "Ukuran",
              hint: "How big the island and its card are", hintID: "Ukuran island dan kartunya", isHidden: false),
        .init(id: .motion, category: .appearance, title: "Motion", titleID: "Gerak",
              hint: "How the island and its pages move", hintID: "Cara island dan halamannya bergerak", isHidden: false),
        .init(id: .sound, category: .soundAndCalls, title: "Sound", titleID: "Suara",
              hint: "Sound effects, typing and message sounds", hintID: "Efek suara, ketikan, dan suara pesan", isHidden: false),
        .init(id: .calls, category: .soundAndCalls, title: "Calls", titleID: "Panggilan",
              hint: "Your microphone and speaker", hintID: "Mikrofon dan speaker", isHidden: false),
        .init(id: .pages, category: .pages, title: "Pages", titleID: "Halaman",
              hint: "Choose which pages the island shows", hintID: "Pilih halaman yang tampil di island", isHidden: false),
        .init(id: .studyAndFocus, category: .privacy, title: "Study and focus", titleID: "Belajar dan fokus",
              hint: "Focus, class and break reminders", hintID: "Pengingat fokus, kelas, dan istirahat", isHidden: false),
        .init(id: .chatPrivacy, category: .privacy, title: "Chat privacy", titleID: "Privasi chat",
              hint: "", hintID: "", isHidden: false),
        .init(id: .clipboardPrivacy, category: .privacy, title: "Clipboard privacy", titleID: "Privasi papan klip",
              hint: "What the history keeps, and for how long", hintID: "Apa yang disimpan riwayat, dan berapa lama", isHidden: false)
    ]

    public static let items: [SettingsItem] = [
        // General
        .init("language", .general, "Language", id: "Bahasa",
              detail: "The language Lumi is shown in. Pages not translated yet stay in English",
              detailID: "Bahasa tampilan Lumi. Halaman yang belum diterjemahkan tetap berbahasa Inggris",
              keywords: "english bahasa indonesia"),
        .init("openAtLogin", .general, "Open at login", id: "Buka saat login",
              detail: "The island is ready as soon as you sign in",
              detailID: "Island langsung siap begitu kamu masuk ke Mac",
              keywords: "launch startup smappservice autostart"),
        .init("setupGuide", .general, "Setup guide", id: "Panduan pengaturan",
              detail: "Connect your accounts, or take the tour of every page again",
              detailID: "Hubungkan akunmu, atau ulangi tur setiap halaman",
              keywords: "set up tour onboarding panduan tur"),
        .init("campusAccounts", .general, "Campus & accounts", id: "Kampus & akun",
              detail: "Active campus, UI faculty and one-door SSO sync",
              detailID: "Kampus aktif, fakultas UI, dan sinkronisasi SSO satu pintu",
              keywords: "ui ugm itb fasilkom scele emas3 slcm sibangku simaster elok edunex teams six sso fakultas", extra: true),
        .init("catchUp", .general, "Catch up when I'm back", id: "Rangkuman saat kembali",
              detail: "After 10 minutes away, sleep or a shutdown, one card shows what you missed",
              detailID: "Setelah 10 menit pergi, tidur, atau dimatikan, satu kartu merangkum yang terlewat",
              keywords: "briefing"),
        .init("sceleAutoTodo", .general, "Add assignments to To-Do", id: "Tambah tugas ke To-Do",
              detail: "Each new SCELE assignment lands in a SCELE group on To-Do",
              detailID: "Setiap tugas baru dari SCELE otomatis masuk ke grup SCELE di To-Do",
              keywords: "lms assignment"),
        .init("studyPlan", .general, "Suggest study plans", id: "Sarankan rencana belajar",
              detail: "Lumi finds free time around your classes. Shows on Calendar",
              detailID: "Lumi mencari waktu luang di sekitar jadwal kelasmu. Tampil di Kalender",
              keywords: "calendar plan"),
        .init("lumi", .general, "Lumi", id: "Lumi",
              detail: "The little character in the island. Off: the plain clock and plain alerts",
              detailID: "Karakter kecil di island. Jika mati: jam polos dan alert sederhana",
              keywords: "mascot maskot character"),
        .init("lumiClock", .general, "Show the time beside her", id: "Tampilkan jam di sampingnya", keywords: "clock time"),
        .init("calm", .general, "Calm mode", id: "Mode tenang",
              detail: "Gentler moments. Always on if your system asks for less motion",
              detailID: "Animasi lebih lembut. Selalu aktif jika sistem meminta pengurangan gerak",
              keywords: "reduce motion"),
        .init("callMe", .general, "What Lumi calls you", id: "Nama panggilanmu",
              detail: "Your name",
              detailID: "Namamu",
              keywords: "name nama"),
        .init("hideFullscreen", .general, "Hide in fullscreen apps", id: "Sembunyikan di app layar penuh", keywords: "fullscreen"),
        .init("smartMode", .general, "Smart mode", id: "Mode pintar",
              detail: "Keeps the island out of sight until your cursor reaches the top of the screen",
              detailID: "Menyembunyikan island sampai kursormu menyentuh tepi atas layar",
              keywords: "auto hide"),
        .init("clock24", .general, "24-hour clock", id: "Jam 24 jam", keywords: "time format"),
        .init("fahrenheit", .general, "Fahrenheit", id: "Fahrenheit", keywords: "celsius temperature suhu"),
        .init("weatherAlerts", .general, "Weather alerts", id: "Peringatan cuaca",
              detail: "Rain on its way, and more. Needs a city on the Weather page",
              detailID: "Peringatan hujan dan cuaca ekstrem. Perlu kota aktif di halaman Cuaca",
              keywords: "rain hujan bmkg open-meteo ensemble"),
        .init("monitor", .general, "Show the island on", id: "Tampilkan island di",
              detail: "Main screen is the one with the menu bar",
              detailID: "Layar utama adalah layar dengan menu bar",
              keywords: "screen display monitor layar"),
        .init("quit", .general, "Leave Lumi", id: "Keluar dari Lumi", keywords: "quit exit keluar"),
        // Updates
        .init("checkUpdates", .updates, "Check for updates", id: "Cek pembaruan",
              detail: "Version, release notes and download",
              detailID: "Versi, catatan rilis, dan unduhan",
              keywords: "version update github release dmg versi"),
        // Appearance
        .init("theme", .appearance, "Theme", id: "Tema", keywords: "dark light glass gradient auto gelap terang"),
        .init("glassStyle", .appearance, "Glass style", id: "Gaya kaca", keywords: "liquid glass auto dark light"),
        .init("transparency", .appearance, "Transparency", id: "Transparansi", keywords: "opacity glass liquid bening"),
        .init("glassClarity", .appearance, "Clarity", id: "Kejernihan",
              detail: "Frosted, Clear or Crystal",
              detailID: "Buram, Jernih, atau Kristal",
              keywords: "frosted clear crystal liquid glass", extra: true),
        .init("glassColour", .appearance, "Glass colour", id: "Warna kaca",
              detail: "Follows the accent colour",
              detailID: "Mengikuti warna aksen",
              keywords: "tint"),
        .init("shine", .appearance, "Shine", id: "Kilau", keywords: "glass rim"),
        .init("gradient", .appearance, "Gradient", id: "Gradien", keywords: "cobalt graphite dusk aurora ember background main glow top glow corner glow"),
        .init("grain", .appearance, "Grain", id: "Butiran", keywords: "noise"),
        .init("accent", .appearance, "Accent", id: "Aksen", keywords: "colour color warna custom"),
        .init("accentFromMusic", .appearance, "Match accent to music", id: "Aksen mengikuti musik", keywords: "album art"),
        // Resting pill
        .init("idle", .restingPill, "Show in pill", id: "Tampilkan di pil", keywords: "clock lyrics weather deadline jam lirik"),
        .init("idleBars", .restingPill, "Equalizer while playing", id: "Equalizer saat musik diputar", keywords: "bars"),
        .init("eqStyle", .restingPill, "Equalizer style", id: "Gaya equalizer", keywords: "bars wave pulse"),
        .init("eqColor", .restingPill, "Equalizer colour", id: "Warna equalizer", keywords: "album accent custom color warna"),
        .init("clockSize", .restingPill, "Text size", id: "Ukuran teks", keywords: "font"),
        .init("lyricOffset", .restingPill, "Lyrics timing", id: "Waktu lirik", keywords: "offset sync"),
        .init("position", .restingPill, "Position", id: "Posisi",
              detail: "Drag the pill to move it; Reset puts it back at the top",
              detailID: "Seret pil untuk memindahkannya; Reset mengembalikannya ke atas",
              keywords: "reset dock top bottom left right floating snap magnetic atas bawah kiri kanan"),
        .init("hoverPeek", .restingPill, "Hover peek", id: "Intip saat hover", keywords: "dwell delay", extra: true),
        .init("marquee", .restingPill, "Scroll long lyrics", id: "Gulir lirik panjang", keywords: "marquee", extra: true),
        // System pop-ups
        .init("popVolume", .systemPopups, "Volume", id: "Volume",
              detail: "Show the volume meter when you turn the sound up or down, or mute it",
              detailID: "Tampilkan indikator volume saat suara dinaikkan, diturunkan, atau dibisukan",
              keywords: "mute"),
        .init("popLockKeys", .systemPopups, "Caps Lock and Num Lock", id: "Caps Lock dan Num Lock",
              detail: "Say when Caps Lock or Num Lock turns on or off",
              detailID: "Beri tahu saat Caps Lock atau Num Lock menyala atau mati"),
        .init("popCharging", .systemPopups, "Charging", id: "Pengisian daya",
              detail: "Say when the charger is plugged in or out. Low battery is always said",
              detailID: "Beri tahu saat pengisi daya dipasang atau dilepas. Baterai lemah selalu diberitahukan",
              keywords: "battery baterai"),
        // Size
        .init("islandSize", .size, "Island size", id: "Ukuran island", keywords: "scale"),
        .init("cardWidth", .size, "Card width", id: "Lebar kartu"),
        .init("cardHeight", .size, "Card height", id: "Tinggi kartu", keywords: "fits the page fixed"),
        // Motion
        .init("anim", .motion, "Animation", id: "Animasi", keywords: "bouncy smooth snappy spring"),
        .init("chatAnim", .motion, "Chat animation", id: "Animasi chat", keywords: "slide pop rise message bubble"),
        .init("pageAnim", .motion, "Page animation", id: "Animasi halaman", keywords: "replay fade slide zoom flip"),
        // Sound
        .init("soundEffects", .sound, "Sound effects", id: "Efek suara", keywords: "mute mech basic bubble press"),
        .init("soundVolume", .sound, "Sound volume", id: "Volume efek"),
        .init("keyboardSounds", .sound, "Keyboard sounds", id: "Suara keyboard", keywords: "typing ketik"),
        .init("messageSound", .sound, "Message sound", id: "Suara pesan", keywords: "chat ping notification"),
        // Calls
        .init("microphone", .calls, "Microphone", id: "Mikrofon",
              detail: "A new microphone applies from your next call",
              detailID: "Mikrofon baru berlaku mulai panggilan berikutnya",
              keywords: "mic input device voice"),
        .init("speaker", .calls, "Speaker", id: "Speaker", keywords: "output device headphones"),
        .init("deviceNames", .calls, "Show device names", id: "Tampilkan nama perangkat",
              detail: "Allow microphone access so your devices show their names",
              detailID: "Izinkan akses mikrofon agar nama perangkatmu ditampilkan",
              keywords: "permission izin"),
        // Pages
        .init("pageToggles", .pages, "Pages", id: "Halaman", keywords: "today calendar playing weather classes due exams inbox todo timer study notes clipboard deadlines prompter friends groups ranks profile shelf apps lumi"),
        // Study and focus
        .init("focusMute", .studyAndFocus, "Mute alerts while focusing", id: "Bisukan alert saat fokus"),
        .init("classMode", .studyAndFocus, "Class mode", id: "Mode kelas",
              detail: "Mutes alerts while you're in class",
              detailID: "Membisukan alert selama kamu sedang di kelas"),
        .init("urgentDeadlines", .studyAndFocus, "Urgent deadlines take over the pill", id: "Tenggat mendesak mengambil alih pil"),
        .init("shareStudy", .studyAndFocus, "Share my study time with friends", id: "Bagikan waktu belajarku ke teman",
              detail: "Off: friends don't see what you're studying, when you started or today's minutes",
              detailID: "Jika mati: teman tidak melihat apa yang kamu pelajari, kapan mulai, atau menit belajar hari ini",
              keywords: "presence privacy"),
        // Chat privacy
        .init("readReceipts", .chatPrivacy, "Read receipts", id: "Tanda dibaca",
              detail: "When off, friends don't see that you read their private messages, and you don't see theirs",
              detailID: "Jika mati, teman tidak melihat saat kamu membaca pesan pribadinya, dan sebaliknya",
              keywords: "seen read dibaca"),
        // Clipboard privacy
        .init("clipPaused", .clipboardPrivacy, "Pause history", id: "Jeda riwayat"),
        .init("clipMask", .clipboardPrivacy, "Hide entries until hovered", id: "Sembunyikan isi sampai di-hover"),
        .init("clipSkipSecrets", .clipboardPrivacy, "Skip passwords and tokens", id: "Lewati kata sandi dan token"),
        .init("clipClear", .clipboardPrivacy, "Auto-clear after", id: "Hapus otomatis setelah", keywords: "1m 5m 15m 1h")
    ]

    public static func category(_ id: SettingsCategoryID) -> SettingsCategory {
        categories.first { $0.id == id }!
    }

    public static func group(_ id: SettingsGroupID) -> SettingsGroup {
        groups.first { $0.id == id }!
    }

    /// Groups shown in a category's sidebar page (hidden Experiments left out, as in Lumi v1.0.5).
    public static func visibleGroups(in category: SettingsCategoryID) -> [SettingsGroup] {
        Self.category(category).groups.map(group).filter { !$0.isHidden }
    }

    public static func items(in group: SettingsGroupID) -> [SettingsItem] {
        items.filter { $0.group == group }
    }

    /// Search across every visible group. Every whitespace-separated term must match (case/diacritic-insensitive)
    /// the item, its group or its category, in English or Indonesian. Empty query → nil (show the category page).
    public static func search(_ query: String) -> [SettingsGroupID: [SettingsItem]]? {
        let terms = normalize(query).split(separator: " ").map(String.init)
        guard !terms.isEmpty else { return nil }
        var result: [SettingsGroupID: [SettingsItem]] = [:]
        for item in items {
            let group = group(item.group)
            guard !group.isHidden else { continue }
            let category = category(group.category)
            let haystack = normalize([item.searchText, group.title, group.titleID, category.title, category.titleID].joined(separator: " "))
            if terms.allSatisfy({ haystack.contains($0) }) {
                result[item.group, default: []].append(item)
            }
        }
        return result
    }

    /// Search hits in sidebar order (category, then group order).
    public static func orderedSearchGroups(_ query: String) -> [(SettingsGroup, [SettingsItem])]? {
        guard let hits = search(query) else { return nil }
        return categories.flatMap(\.groups).compactMap { id in hits[id].map { (group(id), $0) } }
    }

    static func normalize(_ text: String) -> String {
        text.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
            .lowercased()
            .replacingOccurrences(of: "\u{2019}", with: "'")
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
