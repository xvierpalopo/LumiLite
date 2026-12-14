import LumiLiteCore
import SwiftUI

/// Standalone ITB LMS connection manager allowing students to independently enable,
/// connect, sync, and disconnect **Edunex ITB** and/or **Microsoft Teams Assignments**.
public struct ITBConnectionView: View {
    @Bindable private var provider: ITBAggregatedLMSProvider
    private let palette: ThemePalette
    private let language: AppLanguage

    public init(
        provider: ITBAggregatedLMSProvider,
        palette: ThemePalette,
        language: AppLanguage = .id
    ) {
        self.provider = provider
        self.palette = palette
        self.language = language
    }

    public var body: some View {
        let isID = language == .id

        VStack(alignment: .leading, spacing: 9) {
            headerRow(isID: isID)

            ScrollView(.vertical, showsIndicators: false) {
                VStack(alignment: .leading, spacing: 8) {
                    edunexCard(isID: isID)
                    teamsCard(isID: isID)
                }
            }

            footerBar(isID: isID)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    // MARK: - Header

    private func headerRow(isID: Bool) -> some View {
        HStack(spacing: 8) {
            CampusLogoView(campusID: "itb", size: 24)

            VStack(alignment: .leading, spacing: 1) {
                Text(isID ? "Sumber Tugas ITB" : "ITB Assignment Sources")
                    .font(.system(size: 13.5, weight: .bold))
                    .foregroundStyle(palette.foreground)
                Text(isID ? "Hubungkan Edunex dan/atau Microsoft Teams secara mandiri." : "Connect Edunex and/or Microsoft Teams independently.")
                    .font(.system(size: 10))
                    .foregroundStyle(palette.text2)
                    .lineLimit(1)
            }

            Spacer(minLength: 4)

            connectionPill(state: provider.connectionState, isID: isID)
        }
    }

    // MARK: - Edunex Card

    private func edunexCard(isID: Bool) -> some View {
        let edunex = provider.edunex
        return VStack(alignment: .leading, spacing: 7) {
            HStack(spacing: 6) {
                Image(systemName: "graduationcap.fill")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(Color(hex: "#38bdf8"))

                VStack(alignment: .leading, spacing: 1) {
                    Text("Edunex ITB")
                        .font(.system(size: 12.5, weight: .bold))
                        .foregroundStyle(palette.foreground)
                    Text("edunex.itb.ac.id · api-edunex.cognisia.id")
                        .font(.system(size: 9.5, design: .monospaced))
                        .foregroundStyle(palette.text3)
                        .lineLimit(1)
                }

                Spacer(minLength: 4)

                Toggle("", isOn: $provider.isEdunexEnabled)
                    .labelsHidden()
                    .toggleStyle(.switch)
                    .controlSize(.mini)
            }

            HStack(spacing: 6) {
                connectionPill(state: edunex.connectionState, isID: isID)
                if let synced = edunex.lastSyncedAt {
                    Text(shortStamp(synced))
                        .font(.system(size: 9.5))
                        .foregroundStyle(palette.text3)
                }
                Spacer(minLength: 0)
                Text("\(edunex.deadlines.count) \(isID ? "tugas" : "items")")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(palette.text2)
            }

            if let err = edunex.lastError, !err.isEmpty {
                Text(err)
                    .font(.system(size: 10))
                    .foregroundStyle(ThemePalette.danger)
                    .lineLimit(2)
            }

            HStack(spacing: 6) {
                Button {
                    Task {
                        if edunex.isConnected {
                            _ = try? await edunex.fetchDeadlines()
                        } else {
                            try? await edunex.connect()
                        }
                        provider.recomputeAggregatedDeadlines()
                    }
                } label: {
                    HStack(spacing: 4) {
                        if edunex.isSyncing {
                            ProgressView().controlSize(.mini)
                        }
                        Text(edunex.isConnected
                             ? (isID ? "Sinkronkan" : "Sync Now")
                             : (isID ? "Login INA (WebView)" : "Sign In INA (WebView)"))
                            .font(.system(size: 10.5, weight: .semibold))
                    }
                    .foregroundStyle(palette.onAccent)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 5)
                    .background(Capsule().fill(palette.accent))
                }
                .buttonStyle(.plain)
                .disabled(!provider.isEdunexEnabled || edunex.isSyncing)

                if edunex.isConnected {
                    Button(isID ? "Putuskan" : "Disconnect") {
                        Task {
                            await edunex.disconnect()
                            provider.recomputeAggregatedDeadlines()
                        }
                    }
                    .buttonStyle(.plain)
                    .font(.system(size: 10.5, weight: .medium))
                    .foregroundStyle(ThemePalette.danger)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 5)
                    .background(Capsule().fill(ThemePalette.danger.opacity(0.14)))
                }

                Spacer(minLength: 0)
            }
        }
        .padding(10)
        .background(cardBackground)
        .opacity(provider.isEdunexEnabled ? 1.0 : 0.6)
    }

    // MARK: - Microsoft Teams Card

    private func teamsCard(isID: Bool) -> some View {
        let teams = provider.teams
        return VStack(alignment: .leading, spacing: 7) {
            HStack(spacing: 6) {
                Image(systemName: "person.2.badge.gearshape.fill")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(Color(hex: "#818cf8"))

                VStack(alignment: .leading, spacing: 1) {
                    Text("Microsoft Teams Assignments")
                        .font(.system(size: 12.5, weight: .bold))
                        .foregroundStyle(palette.foreground)
                    Text(isID ? "Sadap aman via WebView sementara (tanpa Graph admin consent)" : "Safe ephemeral WebView capture (no Graph admin consent)")
                        .font(.system(size: 9.5))
                        .foregroundStyle(palette.text3)
                        .lineLimit(1)
                }

                Spacer(minLength: 4)

                Toggle("", isOn: $provider.isTeamsEnabled)
                    .labelsHidden()
                    .toggleStyle(.switch)
                    .controlSize(.mini)
            }

            HStack(spacing: 6) {
                connectionPill(state: teams.connectionState, isID: isID)
                if let synced = teams.lastSyncedAt {
                    Text(shortStamp(synced))
                        .font(.system(size: 9.5))
                        .foregroundStyle(palette.text3)
                }
                Spacer(minLength: 0)
                Text("\(teams.deadlines.count) \(isID ? "tugas" : "items")")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(palette.text2)
            }

            if let err = teams.lastError, !err.isEmpty {
                Text(err)
                    .font(.system(size: 10))
                    .foregroundStyle(ThemePalette.danger)
                    .lineLimit(2)
            }

            HStack(spacing: 6) {
                Button {
                    Task {
                        try? await teams.connect()
                        provider.recomputeAggregatedDeadlines()
                    }
                } label: {
                    HStack(spacing: 4) {
                        if teams.isSyncing {
                            ProgressView().controlSize(.mini)
                        }
                        Text(isID ? "Sync Teams (WebView)" : "Sync Teams (WebView)")
                            .font(.system(size: 10.5, weight: .semibold))
                    }
                    .foregroundStyle(palette.onAccent)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 5)
                    .background(Capsule().fill(Color(hex: "#818cf8")))
                }
                .buttonStyle(.plain)
                .disabled(!provider.isTeamsEnabled || teams.isSyncing)

                if teams.isConnected {
                    Button(isID ? "Putuskan" : "Disconnect") {
                        Task {
                            await teams.disconnect()
                            provider.recomputeAggregatedDeadlines()
                        }
                    }
                    .buttonStyle(.plain)
                    .font(.system(size: 10.5, weight: .medium))
                    .foregroundStyle(ThemePalette.danger)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 5)
                    .background(Capsule().fill(ThemePalette.danger.opacity(0.14)))
                }

                Spacer(minLength: 0)
            }
        }
        .padding(10)
        .background(cardBackground)
        .opacity(provider.isTeamsEnabled ? 1.0 : 0.6)
    }

    // MARK: - Footer

    private func footerBar(isID: Bool) -> some View {
        HStack(spacing: 8) {
            Text(isID
                 ? "Total gabungan: \(provider.deadlines.count) tenggat"
                 : "Merged total: \(provider.deadlines.count) deadlines")
                .font(.system(size: 10.5, weight: .medium))
                .foregroundStyle(palette.text2)

            Spacer(minLength: 0)

            Button {
                Task {
                    _ = try? await provider.fetchDeadlines()
                }
            } label: {
                HStack(spacing: 4) {
                    if provider.isSyncing {
                        ProgressView().controlSize(.mini)
                    } else {
                        Image(systemName: "arrow.clockwise")
                            .font(.system(size: 10, weight: .semibold))
                    }
                    Text(isID ? "Sinkronkan Aktif" : "Sync Enabled")
                        .font(.system(size: 10.5, weight: .semibold))
                }
                .foregroundStyle(palette.foreground)
                .padding(.horizontal, 9)
                .padding(.vertical, 4.5)
                .background(Capsule().fill(palette.raised))
            }
            .buttonStyle(.plain)
            .disabled(provider.isSyncing || (!provider.isEdunexEnabled && !provider.isTeamsEnabled))
        }
    }

    // MARK: - Helpers

    private var cardBackground: some View {
        RoundedRectangle(cornerRadius: 12, style: .continuous)
            .fill(palette.raised)
            .overlay(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .stroke(palette.rim, lineWidth: 0.7)
            )
    }

    private func connectionPill(state: CampusConnectionState, isID: Bool) -> some View {
        let (dotColor, label): (Color, String) = {
            switch state {
            case .connected(let account):
                return (ThemePalette.charge, account)
            case .connecting:
                return (ThemePalette.warn, isID ? "Menghubungkan..." : "Connecting...")
            case .error:
                return (ThemePalette.danger, isID ? "Perlu masuk ulang" : "Error")
            case .disconnected:
                return (palette.text3, isID ? "Belum terhubung" : "Disconnected")
            }
        }()

        return HStack(spacing: 4) {
            Circle().fill(dotColor).frame(width: 5.5, height: 5.5)
            Text(label)
                .font(.system(size: 10, weight: .medium))
                .foregroundStyle(palette.text2)
                .lineLimit(1)
        }
        .padding(.horizontal, 6.5)
        .padding(.vertical, 2)
        .background(Capsule().fill(palette.pressed))
    }

    private func shortStamp(_ date: Date) -> String {
        let fmt = DateFormatter()
        fmt.dateStyle = .none
        fmt.timeStyle = .short
        return fmt.string(from: date)
    }
}
