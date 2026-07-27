import AppKit
import SwiftUI

struct AgentPane: View {
    @Bindable private var appState = AppState.shared
    @State private var provider: AgentProvider = CustomAgentSettings.provider
    @State private var customBaseURL: String = CustomAgentSettings.baseURLString
    @State private var customModel: String = CustomAgentSettings.model
    @State private var hasAnthropicKey: Bool = false
    @State private var maskedAnthropicKey: String = ""
    @State private var anthropicDraft: String = ""
    @State private var hasCustomKey: Bool = false
    @State private var maskedCustomKey: String = ""
    @State private var customKeyDraft: String = ""
    @FocusState private var focusedField: Field?

    private enum Field: Hashable {
        case anthropicKey, customBaseURL, customModel, customKey
    }

    private let consoleURL = URL(string: "https://console.anthropic.com/settings/keys")!

    var body: some View {
        VStack(alignment: .leading, spacing: AppTheme.Spacing.xxl) {
            SettingsSection(title: "AI Chat") {
                providerPicker
                if provider == .anthropic {
                    anthropicSection
                } else {
                    customSection
                }
            }
            SettingsSection(title: "Integrations") {
                mcpSection
            }
        }
        .onAppear(perform: refresh)
        .onChange(of: provider) { _, newValue in
            CustomAgentSettings.provider = newValue
        }
        .onChange(of: customBaseURL) { _, newValue in
            CustomAgentSettings.baseURLString = newValue
        }
        .onChange(of: customModel) { _, newValue in
            CustomAgentSettings.model = newValue
        }
    }

    private var providerPicker: some View {
        VStack(alignment: .leading, spacing: AppTheme.Spacing.smMd) {
            Text("Provider")
                .font(.system(size: AppTheme.FontSize.md, weight: AppTheme.FontWeight.medium))
                .foregroundStyle(AppTheme.Text.primaryColor)

            Text("Anthropic uses Claude directly or Palmier cloud. Custom talks to any OpenAI-compatible endpoint (Ollama, LM Studio, OpenRouter).")
                .font(.system(size: AppTheme.FontSize.sm))
                .foregroundStyle(AppTheme.Text.tertiaryColor)
                .fixedSize(horizontal: false, vertical: true)

            Picker("Provider", selection: $provider) {
                ForEach(AgentProvider.allCases) { provider in
                    Text(provider.displayName).tag(provider)
                }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
        }
    }

    // MARK: - Anthropic

    private var anthropicSection: some View {
        VStack(alignment: .leading, spacing: AppTheme.Spacing.smMd) {
            anthropicHeader
            anthropicKeyField
        }
        .padding(.top, AppTheme.Spacing.md)
    }

    private var anthropicHeader: some View {
        VStack(alignment: .leading, spacing: AppTheme.Spacing.xs) {
            Text("Anthropic API Key")
                .font(.system(size: AppTheme.FontSize.md, weight: AppTheme.FontWeight.medium))
                .foregroundStyle(AppTheme.Text.primaryColor)

            HStack(alignment: .firstTextBaseline, spacing: AppTheme.Spacing.sm) {
                Text("Optional. Without a key, signed-in accounts use Palmier cloud. Stored in the macOS Keychain.")
                    .font(.system(size: AppTheme.FontSize.sm))
                    .foregroundStyle(AppTheme.Text.tertiaryColor)
                    .fixedSize(horizontal: false, vertical: true)

                Button(action: { NSWorkspace.shared.open(consoleURL, configuration: .init(), completionHandler: nil) }) {
                    HStack(spacing: AppTheme.Spacing.xxs) {
                        Text("Get Anthropic API key")
                        Image(systemName: "arrow.up.right")
                            .font(.system(size: AppTheme.FontSize.xs, weight: AppTheme.FontWeight.semibold))
                    }
                    .font(.system(size: AppTheme.FontSize.sm))
                    .foregroundStyle(AppTheme.Accent.link)
                }
                .buttonStyle(.plain)
                .fixedSize()
                .pointerStyle(.link)
            }
        }
    }

    private var anthropicKeyField: some View {
        HStack(spacing: AppTheme.Spacing.sm) {
            secureField(
                placeholder: hasAnthropicKey ? maskedAnthropicKey : "sk-ant-…",
                text: $anthropicDraft,
                field: .anthropicKey,
                onSubmit: saveAnthropicKey
            )
            keyTrailingControl(
                draft: anthropicDraft,
                hasKey: hasAnthropicKey,
                save: saveAnthropicKey,
                remove: removeAnthropicKey
            )
        }
    }

    // MARK: - Custom

    private var customSection: some View {
        VStack(alignment: .leading, spacing: AppTheme.Spacing.md) {
            customEndpointFields
            customKeyFields
            customPresets
        }
        .padding(.top, AppTheme.Spacing.md)
    }

    private var customEndpointFields: some View {
        VStack(alignment: .leading, spacing: AppTheme.Spacing.smMd) {
            Text("Endpoint")
                .font(.system(size: AppTheme.FontSize.md, weight: AppTheme.FontWeight.medium))
                .foregroundStyle(AppTheme.Text.primaryColor)

            Text("OpenAI-compatible base URL ending in /v1. API key optional for local servers.")
                .font(.system(size: AppTheme.FontSize.sm))
                .foregroundStyle(AppTheme.Text.tertiaryColor)
                .fixedSize(horizontal: false, vertical: true)

            plainField(
                placeholder: "http://127.0.0.1:11434/v1",
                text: $customBaseURL,
                field: .customBaseURL
            )
            plainField(
                placeholder: "Model id (e.g. qwen3.5:35b)",
                text: $customModel,
                field: .customModel
            )
        }
    }

    private var customKeyFields: some View {
        VStack(alignment: .leading, spacing: AppTheme.Spacing.smMd) {
            Text("API Key (optional)")
                .font(.system(size: AppTheme.FontSize.md, weight: AppTheme.FontWeight.medium))
                .foregroundStyle(AppTheme.Text.primaryColor)

            HStack(spacing: AppTheme.Spacing.sm) {
                secureField(
                    placeholder: hasCustomKey ? maskedCustomKey : "Optional for Ollama / LM Studio",
                    text: $customKeyDraft,
                    field: .customKey,
                    onSubmit: saveCustomKey
                )
                keyTrailingControl(
                    draft: customKeyDraft,
                    hasKey: hasCustomKey,
                    save: saveCustomKey,
                    remove: removeCustomKey
                )
            }
        }
    }

    private var customPresets: some View {
        HStack(spacing: AppTheme.Spacing.sm) {
            Button("Ollama") {
                if customBaseURL.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    customBaseURL = "http://127.0.0.1:11434/v1"
                }
                if customModel.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    customModel = "qwen3.5:latest"
                }
            }
            .buttonStyle(.capsule(.secondary, size: .regular))

            Button("LM Studio") {
                customBaseURL = "http://127.0.0.1:1234/v1"
            }
            .buttonStyle(.capsule(.secondary, size: .regular))
        }
    }

    // MARK: - Shared fields

    private func plainField(placeholder: String, text: Binding<String>, field: Field) -> some View {
        TextField(placeholder, text: text)
            .textFieldStyle(.plain)
            .focused($focusedField, equals: field)
            .font(.system(size: AppTheme.FontSize.sm, design: .monospaced))
            .foregroundStyle(AppTheme.Text.primaryColor)
            .padding(.horizontal, AppTheme.Spacing.md)
            .padding(.vertical, AppTheme.Spacing.smMd)
            .background(
                RoundedRectangle(cornerRadius: AppTheme.Radius.sm)
                    .fill(Color.black.opacity(AppTheme.Opacity.muted))
            )
            .overlay(
                RoundedRectangle(cornerRadius: AppTheme.Radius.sm)
                    .strokeBorder(
                        focusedField == field ? AppTheme.Border.primaryColor : AppTheme.Border.subtleColor,
                        lineWidth: AppTheme.BorderWidth.thin
                    )
            )
            .animation(.easeOut(duration: AppTheme.Anim.hover), value: focusedField)
    }

    private func secureField(
        placeholder: String,
        text: Binding<String>,
        field: Field,
        onSubmit: @escaping () -> Void
    ) -> some View {
        SecureField(placeholder, text: text)
            .textFieldStyle(.plain)
            .focused($focusedField, equals: field)
            .font(.system(size: AppTheme.FontSize.sm, design: .monospaced))
            .foregroundStyle(AppTheme.Text.primaryColor)
            .onSubmit(onSubmit)
            .padding(.horizontal, AppTheme.Spacing.md)
            .padding(.vertical, AppTheme.Spacing.smMd)
            .background(
                RoundedRectangle(cornerRadius: AppTheme.Radius.sm)
                    .fill(Color.black.opacity(AppTheme.Opacity.muted))
            )
            .overlay(
                RoundedRectangle(cornerRadius: AppTheme.Radius.sm)
                    .strokeBorder(
                        focusedField == field ? AppTheme.Border.primaryColor : AppTheme.Border.subtleColor,
                        lineWidth: AppTheme.BorderWidth.thin
                    )
            )
            .animation(.easeOut(duration: AppTheme.Anim.hover), value: focusedField)
    }

    @ViewBuilder
    private func keyTrailingControl(
        draft: String,
        hasKey: Bool,
        save: @escaping () -> Void,
        remove: @escaping () -> Void
    ) -> some View {
        let trimmed = draft.trimmingCharacters(in: .whitespaces)
        if !trimmed.isEmpty {
            Button("Save", action: save)
                .buttonStyle(.capsule(.prominent, size: .regular))
                .controlSize(.large)
        } else if hasKey {
            Button(action: remove) {
                Image(systemName: "trash")
                    .font(.system(size: AppTheme.FontSize.md))
                    .foregroundStyle(AppTheme.Text.secondaryColor)
                    .frame(width: AppTheme.IconSize.md, height: AppTheme.IconSize.md)
            }
            .buttonStyle(.capsule(.secondary, size: .regular))
            .controlSize(.large)
            .help("Remove API key")
        }
    }

    private func refresh() {
        provider = CustomAgentSettings.provider
        customBaseURL = CustomAgentSettings.baseURLString
        customModel = CustomAgentSettings.model
        Task { @MainActor in
            let anthropic = await Self.loadAnthropicKey()
            applyAnthropicKey(anthropic)
            let custom = await Self.loadCustomKey()
            applyCustomKey(custom)
        }
    }

    private func applyAnthropicKey(_ key: String) {
        hasAnthropicKey = !key.isEmpty
        maskedAnthropicKey = mask(key)
    }

    private func applyCustomKey(_ key: String) {
        hasCustomKey = !key.isEmpty
        maskedCustomKey = mask(key)
    }

    private func saveAnthropicKey() {
        let key = anthropicDraft.trimmingCharacters(in: .whitespaces)
        guard !key.isEmpty else { return }
        anthropicDraft = ""
        focusedField = nil
        Task { @MainActor in
            await Task.detached(priority: .userInitiated) {
                AnthropicKeychain.save(key)
            }.value
            applyAnthropicKey(key)
        }
    }

    private func removeAnthropicKey() {
        anthropicDraft = ""
        Task { @MainActor in
            await Task.detached(priority: .userInitiated) {
                AnthropicKeychain.delete()
            }.value
            applyAnthropicKey("")
        }
    }

    private func saveCustomKey() {
        let key = customKeyDraft.trimmingCharacters(in: .whitespaces)
        guard !key.isEmpty else { return }
        customKeyDraft = ""
        focusedField = nil
        Task { @MainActor in
            await Task.detached(priority: .userInitiated) {
                CustomKeychain.save(key)
            }.value
            applyCustomKey(key)
        }
    }

    private func removeCustomKey() {
        customKeyDraft = ""
        Task { @MainActor in
            await Task.detached(priority: .userInitiated) {
                CustomKeychain.delete()
            }.value
            applyCustomKey("")
        }
    }

    private static func loadAnthropicKey() async -> String {
        await Task.detached(priority: .utility) {
            AnthropicKeychain.load() ?? ""
        }.value
    }

    private static func loadCustomKey() async -> String {
        await Task.detached(priority: .utility) {
            CustomKeychain.load() ?? ""
        }.value
    }

    private func mask(_ key: String) -> String {
        guard key.count > 4 else { return String(repeating: "\u{2022}", count: 32) }
        return String(repeating: "\u{2022}", count: 36) + key.suffix(4)
    }

    // MARK: - MCP server

    private var mcpSection: some View {
        VStack(alignment: .leading, spacing: AppTheme.Spacing.smMd) {
            mcpHeader
            mcpStatusRow
        }
    }

    private var mcpHeader: some View {
        VStack(alignment: .leading, spacing: AppTheme.Spacing.xs) {
            Text("MCP Server")
                .font(.system(size: AppTheme.FontSize.md, weight: AppTheme.FontWeight.medium))
                .foregroundStyle(AppTheme.Text.primaryColor)

            HStack(alignment: .firstTextBaseline, spacing: AppTheme.Spacing.sm) {
                Text("Lets external clients like Cursor, Claude Desktop, Claude Code, and Codex edit your timeline.")
                    .font(.system(size: AppTheme.FontSize.sm))
                    .foregroundStyle(AppTheme.Text.tertiaryColor)
                    .fixedSize(horizontal: false, vertical: true)

                Button(action: openInstructions) {
                    HStack(spacing: AppTheme.Spacing.xxs) {
                        Text("Setup instructions")
                        Image(systemName: "arrow.up.right")
                            .font(.system(size: AppTheme.FontSize.xs, weight: AppTheme.FontWeight.semibold))
                    }
                    .font(.system(size: AppTheme.FontSize.sm))
                    .foregroundStyle(AppTheme.Accent.link)
                }
                .buttonStyle(.plain)
                .fixedSize()
                .pointerStyle(.link)
            }
        }
    }

    private var mcpStatusRow: some View {
        HStack(spacing: AppTheme.Spacing.sm) {
            HStack(spacing: AppTheme.Spacing.sm) {
                Circle()
                    .fill((appState.mcpService?.isRunning ?? false) ? AppTheme.Status.successColor : AppTheme.Text.mutedColor)
                    .frame(width: AppTheme.Spacing.smMd, height: AppTheme.Spacing.smMd)

                if appState.mcpService?.isRunning ?? false {
                    HStack(alignment: .firstTextBaseline, spacing: AppTheme.Spacing.xxs) {
                        Text("Running on")
                            .foregroundStyle(AppTheme.Text.secondaryColor)
                        Text("127.0.0.1:\(String(MCPService.port))")
                            .font(.system(size: AppTheme.FontSize.sm, design: .monospaced))
                            .foregroundStyle(AppTheme.Text.primaryColor)
                    }
                } else {
                    Text("Stopped")
                        .foregroundStyle(AppTheme.Text.tertiaryColor)
                }
            }
            .font(.system(size: AppTheme.FontSize.sm))

            Spacer()

            Toggle(
                "",
                isOn: Binding(
                    get: { (appState.mcpService?.isRunning ?? false) },
                    set: { appState.setMCPEnabled($0) }
                )
            )
            .labelsHidden()
            .toggleStyle(.switch)
            .controlSize(.mini)
            .accessibilityLabel("MCP Server")
        }
        .padding(.top, AppTheme.Spacing.xs)
    }

    private func openInstructions() {
        HelpWindowController.shared.show(tab: .mcp)
    }
}
