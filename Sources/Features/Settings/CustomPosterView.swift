import SwiftUI

/// Edits poster settings on the television without serving the URL to the local network.
struct CustomPosterView: View {
    @Environment(\.nuvioColors) private var colors
    @Environment(AppSettings.self) private var settings

    @State private var draftPattern = ""

    private var pattern: String { settings.layout.customPosterUrlPattern }

    private var enabledScreens: Set<CustomPosterScreen> {
        CustomPosterScreen.from(keys: settings.layout.customPosterEnabledScreens)
    }

    var body: some View {
        NuvioScreenBackground {
            ScrollView(.vertical, showsIndicators: false) {
                VStack(alignment: .leading, spacing: NuvioTheme.components.settings.rowGap) {
                    Text(L10n.text("settings.poster.title", fallback: "Poster artwork"))
                        .nuvioText(NuvioTextStyles.display)
                        .foregroundStyle(colors.textPrimary)

                    editorCard
                    patternCard
                    screensCard
                }
                .padding(.bottom, NuvioTheme.spacing.xxxl)
            }
            .scrollClipDisabled()
        }
        .onAppear { draftPattern = pattern }
    }

    private var editorCard: some View {
        SettingsCard(title: L10n.text("settings.poster.edit_on_tv", fallback: "Edit poster URL")) {
            VStack(alignment: .leading, spacing: NuvioTheme.spacing.lg) {
                Text(L10n.text("settings.poster.edit_on_tv_help", fallback: "Enter the URL with the Apple TV keyboard, or use the keyboard on your paired phone."))
                    .nuvioText(NuvioTextStyles.bodyCompact)
                    .foregroundStyle(colors.textSecondary)
                TextField("https://…", text: $draftPattern)
                    .autocorrectionDisabled()
                    .textInputAutocapitalization(.never)
                HStack {
                    Button(L10n.text("common.save", fallback: "Save")) {
                        settings.layout.customPosterUrlPattern = draftPattern.trimmingCharacters(in: .whitespacesAndNewlines)
                        draftPattern = settings.layout.customPosterUrlPattern
                    }
                    Button(L10n.text("common.reset", fallback: "Reset")) {
                        draftPattern = ""
                        settings.layout.customPosterUrlPattern = ""
                    }
                }
            }
            .padding(NuvioTheme.spacing.lg)
        }
    }

    /// What is stored, and whether it resolves. Shown here as well as on the phone because this is
    /// the screen a viewer comes back to when the posters did not change and they want to know why.
    private var patternCard: some View {
        SettingsCard(title: L10n.text("settings.poster.current", fallback: "Current pattern")) {
            VStack(alignment: .leading, spacing: NuvioTheme.spacing.sm) {
                if pattern.isEmpty {
                    Text(L10n.text(
                        "settings.poster.none",
                        fallback: "None — each addon's own artwork is used."
                    ))
                    .nuvioText(NuvioTextStyles.bodyCompact)
                    .foregroundStyle(colors.textTertiary)
                } else {
                    Text(pattern)
                        .nuvioText(NuvioTextStyles.bodyCompact)
                        .foregroundStyle(colors.textPrimary)
                        .fixedSize(horizontal: false, vertical: true)

                    ForEach(CustomPosterPage.previews(pattern: pattern), id: \.label) { preview in
                        VStack(alignment: .leading, spacing: NuvioTheme.spacing.xxs) {
                            Text(preview.label)
                                .nuvioText(NuvioTextStyles.metadata)
                                .foregroundStyle(colors.textTertiary)
                            Text(preview.resolved ?? L10n.text(
                                "settings.poster.unresolved",
                                fallback: "No URL — the addon's own poster is kept."
                            ))
                            .nuvioText(NuvioTextStyles.bodyCompact)
                            .foregroundStyle(
                                preview.resolved == nil ? colors.warning : colors.textSecondary
                            )
                            .fixedSize(horizontal: false, vertical: true)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
            }
            .frame(maxWidth: dp(760), alignment: .leading)
            .padding(NuvioTheme.spacing.lg)
        }
    }

    private var screensCard: some View {
        SettingsCard(
            title: L10n.text("settings.poster.where", fallback: "Where it applies"),
            footnote: L10n.text(
                "settings.poster.where_footnote",
                fallback: "Each screen left on multiplies the requests to the service."
            )
        ) {
            VStack(spacing: 0) {
                ForEach(CustomPosterScreen.allCases, id: \.rawValue) { screen in
                    SettingsToggle(
                        title: screen.displayName,
                        isOn: Binding(
                            get: { enabledScreens.contains(screen) },
                            set: { setScreen(screen, enabled: $0) }
                        )
                    )
                }
            }
            .padding(.vertical, NuvioTheme.spacing.xs)
        }
    }

    /// Turning the last screen off would store an empty list, which `CustomPosterScreen.from`
    /// reads as *every* screen — so it is written as the full set minus that one instead. An
    /// upgrade has to read empty as "all"; a viewer switching everything off means none.
    private func setScreen(_ screen: CustomPosterScreen, enabled: Bool) {
        var screens = enabledScreens
        if enabled { screens.insert(screen) } else { screens.remove(screen) }
        settings.layout.customPosterEnabledScreens = screens.isEmpty
            ? ["none"]
            : CustomPosterScreen.allCases.filter(screens.contains).map(\.rawValue)
    }

}
