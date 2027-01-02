import SwiftUI

/// Edits the custom accent on the television and previews the resulting palette.
struct CustomThemeView: View {
    @Environment(\.nuvioColors) private var colors
    @Environment(AppSettings.self) private var settings

    @State private var draftAccent = ""
    @State private var invalidAccent = false

    private var accentHex: String { settings.app.customThemeAccentHex }
    private var palette: ThemeColorPalette {
        CustomThemePalette.palette(accentHex: accentHex)
    }

    var body: some View {
        NuvioScreenBackground {
            ScrollView(.vertical, showsIndicators: false) {
                VStack(alignment: .leading, spacing: NuvioTheme.components.settings.rowGap) {
                    Text(L10n.text("settings.appearance.custom_theme", fallback: "Custom"))
                        .nuvioText(NuvioTextStyles.display)
                        .foregroundStyle(colors.textPrimary)

                    editorCard
                    previewCard
                }
                .padding(.bottom, NuvioTheme.spacing.xxxl)
            }
            .scrollClipDisabled()
        }
        .onAppear { draftAccent = accentHex }
    }

    private var editorCard: some View {
        SettingsCard(title: L10n.text("settings.appearance.edit_on_tv", fallback: "Set accent colour")) {
            VStack(alignment: .leading, spacing: NuvioTheme.spacing.lg) {
                TextField("Hex colour, e.g. FF4400", text: $draftAccent)
                    .autocorrectionDisabled()
                    .textInputAutocapitalization(.never)
                if invalidAccent {
                    Text("Enter a valid six-digit hex colour.")
                        .nuvioText(NuvioTextStyles.bodyCompact)
                        .foregroundStyle(colors.error)
                }
                HStack {
                    Button("Save") {
                        guard let components = CustomThemePalette.components(fromHex: draftAccent) else {
                            invalidAccent = true
                            return
                        }
                        settings.app.customThemeAccentHex = CustomThemePalette.hex(components)
                        draftAccent = settings.app.customThemeAccentHex
                        invalidAccent = false
                    }
                    Button("Reset") {
                        settings.app.customThemeAccentHex = CustomThemePalette.defaultHex
                        draftAccent = settings.app.customThemeAccentHex
                        invalidAccent = false
                    }
                }
            }
            .padding(NuvioTheme.spacing.lg)
        }
    }

    /// The derived palette, at the size and distance it will actually be seen from.
    private var previewCard: some View {
        SettingsCard(
            title: L10n.text("settings.appearance.custom_preview", fallback: "Preview"),
            footnote: L10n.text(
                "settings.appearance.custom_preview_footnote",
                fallback: "The focus ring is the one to judge — it is what tells you where you are."
            )
        ) {
            VStack(alignment: .leading, spacing: NuvioTheme.spacing.lg) {
                Text("#\(accentHex)")
                    .nuvioText(NuvioTextStyles.cardTitle)
                    .foregroundStyle(colors.textPrimary)

                HStack(spacing: NuvioTheme.spacing.md) {
                    swatch(palette.secondary, L10n.text("settings.appearance.swatch_accent", fallback: "Accent"))
                    swatch(palette.secondaryVariant, L10n.text("settings.appearance.swatch_pressed", fallback: "Pressed"))
                    swatch(palette.focusRing, L10n.text("settings.appearance.swatch_focus", fallback: "Focus"))
                    swatch(palette.backgroundCard, L10n.text("settings.appearance.swatch_card", fallback: "Card"))
                }

                // A real card in the real palette, because four squares do not answer the
                // question the viewer is actually asking.
                HStack(spacing: NuvioTheme.spacing.md) {
                    RoundedRectangle(cornerRadius: NuvioTheme.radii.md, style: .continuous)
                        .fill(palette.backgroundCard)
                        .frame(width: dp(220), height: dp(96))
                        .overlay {
                            RoundedRectangle(cornerRadius: NuvioTheme.radii.md, style: .continuous)
                                .strokeBorder(palette.focusRing, lineWidth: NuvioTheme.strokes.medium)
                        }
                        .overlay {
                            Text(L10n.text("settings.appearance.swatch_focused", fallback: "Focused"))
                                .nuvioText(NuvioTextStyles.cardTitle)
                                .foregroundStyle(colors.textPrimary)
                        }

                    Text(L10n.text("detail.play", fallback: "Play"))
                        .nuvioText(NuvioTextStyles.button)
                        .foregroundStyle(palette.onSecondary)
                        .padding(.horizontal, NuvioTheme.spacing.xl)
                        .frame(height: NuvioTheme.components.buttonHeight)
                        .background {
                            Capsule().fill(palette.secondary)
                        }
                }
            }
            .padding(NuvioTheme.spacing.lg)
        }
    }

    private func swatch(_ colour: Color, _ label: String) -> some View {
        VStack(alignment: .leading, spacing: NuvioTheme.spacing.xxs) {
            RoundedRectangle(cornerRadius: NuvioTheme.radii.sm, style: .continuous)
                .fill(colour)
                .frame(width: dp(92), height: dp(52))
            Text(label)
                .nuvioText(NuvioTextStyles.metadata)
                .foregroundStyle(colors.textTertiary)
        }
    }

}
