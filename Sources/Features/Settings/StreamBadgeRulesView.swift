import SwiftUI

/// Manages badge packs directly on the television.
struct StreamBadgeRulesView: View {
    @Environment(\.nuvioColors) private var colors
    @Environment(AppSettings.self) private var settings

    @State private var packURL = ""
    @State private var processing = false
    /// What the last submission did, shown on both screens. Held here rather than in the page so
    /// the television says the same thing the phone does.
    @State private var notice: String?

    private var rules: StreamBadgeRules { settings.streamBadges.rules }

    var body: some View {
        NuvioScreenBackground {
            ScrollView(.vertical, showsIndicators: false) {
                VStack(alignment: .leading, spacing: NuvioTheme.components.settings.rowGap) {
                    Text(L10n.text("settings.badges.title", fallback: "Badge rules"))
                        .nuvioText(NuvioTextStyles.display)
                        .foregroundStyle(colors.textPrimary)

                    editorCard
                    packsCard
                }
                .padding(.bottom, NuvioTheme.spacing.xxxl)
            }
            .scrollClipDisabled()
        }
    }

    private var editorCard: some View {
        SettingsCard(title: L10n.text("settings.badges.add_on_tv", fallback: "Add a badge pack")) {
            VStack(alignment: .leading, spacing: NuvioTheme.spacing.lg) {
                TextField("https://…", text: $packURL)
                    .autocorrectionDisabled()
                    .textInputAutocapitalization(.never)
                Button(L10n.text("settings.badges.import", fallback: "Import")) {
                    Task { await handle(["action": "import", "url": packURL]) }
                }
                if let notice {
                    Text(notice)
                        .nuvioText(NuvioTextStyles.bodyCompact)
                        .foregroundStyle(colors.textPrimary)
                }
            }
            .padding(NuvioTheme.spacing.lg)
        }
    }

    private var packsCard: some View {
        SettingsCard(title: L10n.text("settings.badges.imported", fallback: "Imported")) {
            VStack(alignment: .leading, spacing: NuvioTheme.spacing.md) {
                if rules.hasImport {
                    ForEach(rules.imports) { entry in
                        VStack(alignment: .leading, spacing: NuvioTheme.spacing.xxs) {
                            Text(entry.sourceUrl)
                                .nuvioText(NuvioTextStyles.cardTitle)
                                .foregroundStyle(colors.textPrimary)
                                .lineLimit(2)
                            Text(summary(for: entry))
                                .nuvioText(NuvioTextStyles.metadata)
                                .foregroundStyle(entry.isActive ? colors.secondary : colors.textTertiary)
                            HStack {
                                if !entry.isActive {
                                    Button("Apply") { Task { await handle(["action": "activate", "url": entry.sourceUrl]) } }
                                }
                                Button("Refresh") { Task { await handle(["action": "refresh", "url": entry.sourceUrl]) } }
                                Button("Remove") { Task { await handle(["action": "remove", "url": entry.sourceUrl]) } }
                            }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                } else {
                    Text(L10n.text("settings.badges.none_yet", fallback: "No packs yet. Streams show the app's own badges until you add one."))
                        .nuvioText(NuvioTextStyles.bodyCompact)
                        .foregroundStyle(colors.textTertiary)
                }
            }
            .padding(NuvioTheme.spacing.lg)
        }
    }

    private func summary(for entry: StreamBadgeImport) -> String {
        let count = entry.filters.count == 1 ? "1 rule" : "\(entry.filters.count) rules"
        let enabled = entry.enabledFilterCount == entry.filters.count
            ? ""
            : " · \(entry.enabledFilterCount) on"
        return entry.isActive ? "Applied · \(count)\(enabled)" : "\(count)\(enabled)"
    }

    private func handle(_ fields: [String: String]) async {
        guard !processing else { return }
        processing = true
        defer { processing = false }
        let url = fields["url"]?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""

        switch fields["action"] {
        case "import", "refresh":
            guard !url.isEmpty else {
                notice = L10n.text("settings.badges.enter_link", fallback: "Enter a link to a badge file.")
                return
            }
            do {
                let imported = try await StreamBadgeImporter.load(from: url)
                let existing = settings.streamBadges.rules
                // Re-fetching a pack that is not the applied one must not steal the selection —
                // the viewer asked to update it, not to switch to it.
                let wasKnownAndInactive = existing.imports.contains {
                    $0.sourceUrl.caseInsensitiveCompare(url) == .orderedSame && !$0.isActive
                }
                settings.streamBadges.rules = existing.upserting(
                    imported, activate: !wasKnownAndInactive
                )
                let count = imported.filters.count == 1 ? "1 rule" : "\(imported.filters.count) rules"
                notice = "Imported \(count)."
            } catch {
                notice = error.localizedDescription
            }
        case "activate":
            settings.streamBadges.rules = settings.streamBadges.rules.settingActive(url)
            notice = L10n.text("settings.badges.applied", fallback: "Applied that pack.")
        case "remove":
            settings.streamBadges.rules = settings.streamBadges.rules.removing(url)
            notice = L10n.text("settings.badges.removed", fallback: "Removed that pack.")
        default:
            break
        }
    }
}
