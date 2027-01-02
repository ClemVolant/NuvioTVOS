import SwiftUI

/// Edits stream templates on the television without serving them over HTTP.
struct StreamFormatEditorView: View {
    @Environment(\.nuvioColors) private var colors
    @Environment(AppSettings.self) private var settings

    @State private var draftName = ""
    @State private var draftDescription = ""

    private var templates: DebridStreamTemplates { settings.debrid.streamTemplates }

    private var preview: DebridStreamFormatter.Rendered {
        DebridStreamFormatter.render(
            stream: DebridFormatterPage.sampleStream,
            attributes: nil,
            service: settings.debrid.activeResolver?.provider ?? .realDebrid,
            isCached: true,
            templates: templates.resolved
        )
    }

    var body: some View {
        NuvioScreenBackground {
            ScrollView(.vertical, showsIndicators: false) {
                VStack(alignment: .leading, spacing: NuvioTheme.components.settings.rowGap) {
                    Text(L10n.text("settings.format_editor.title", fallback: "Stream format"))
                        .nuvioText(NuvioTextStyles.display)
                        .foregroundStyle(colors.textPrimary)

                    editorCard
                    previewCard
                }
                .padding(.bottom, NuvioTheme.spacing.xxxl)
            }
            .scrollClipDisabled()
        }
        .onAppear {
            draftName = templates.name
            draftDescription = templates.description
        }
    }

    private var editorCard: some View {
        SettingsCard(title: L10n.text("settings.format_editor.edit_on_tv", fallback: "Edit stream format")) {
            VStack(alignment: .leading, spacing: NuvioTheme.spacing.lg) {
                TextField("Name template", text: $draftName)
                    .autocorrectionDisabled()
                    .textInputAutocapitalization(.never)
                TextField("Description template", text: $draftDescription)
                    .autocorrectionDisabled()
                    .textInputAutocapitalization(.never)
                HStack {
                    Button("Save") {
                        settings.debrid.streamTemplates = DebridStreamTemplates(name: draftName, description: draftDescription)
                    }
                    Button("Reset") {
                        settings.debrid.streamTemplates = .default
                        draftName = templates.name
                        draftDescription = templates.description
                    }
                }
            }
            .padding(NuvioTheme.spacing.lg)
        }
    }

    private var previewCard: some View {
        SettingsCard(title: L10n.text("settings.format_editor.preview", fallback: "Preview")) {
                VStack(alignment: .leading, spacing: NuvioTheme.spacing.sm) {
                    Text(preview.name.nilIfBlank ?? "—")
                        .nuvioText(NuvioTextStyles.cardTitle)
                        .foregroundStyle(colors.textPrimary)
                    Text(preview.description.nilIfBlank ?? "—")
                        .nuvioText(NuvioTextStyles.bodyCompact)
                        .foregroundStyle(colors.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(NuvioTheme.spacing.lg)
                // The preview is what a save is *for*, so it has to redraw when one lands.
        }
    }

}
