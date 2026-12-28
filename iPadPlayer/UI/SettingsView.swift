import SwiftUI

struct SettingsView: View {
    @Environment(AppState.self) private var app
    @Environment(\.dismiss) private var dismiss
    @FocusState private var focusedField: Field?
    @State private var translationModels: [String] = []
    @State private var translationModelsError: String?
    @State private var isLoadingModels = false
    @State private var discoveredShares: [String] = []
    @State private var isDiscoveringShares = false
    @State private var shareDiscoveryError: String?

    private enum Field: Hashable {
        case smbHost, smbShare, smbRootPath, smbUsername, smbPassword, smbDomain
        case asrEndpoint, asrModel, asrLanguage
        case translationEndpoint, translationModel, translationKey
    }

    private func refreshTranslationModels() async {
        isLoadingModels = true
        defer { isLoadingModels = false }
        switch await app.settings.fetchTranslationModels() {
        case .success(let models):
            translationModels = models
            translationModelsError = models.isEmpty ? "服务器没有返回模型" : nil
            if !models.isEmpty, !models.contains(app.settings.translation.model) {
                app.settings.translation.model = models[0]
            }
        case .failure(let error):
            translationModels = []
            translationModelsError = "获取模型失败：\(error)"
        }
    }

    var body: some View {
        @Bindable var settings = app.settings
        NavigationStack {
            Form {
                Section("SMB") {
                    TextField("服务器", text: $settings.smb.host)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .keyboardType(.URL)
                        .textContentType(.URL)
                        .focused($focusedField, equals: .smbHost)
                    TextField("共享", text: $settings.smb.share)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .focused($focusedField, equals: .smbShare)
                    Button {
                        Task { await discoverShares() }
                    } label: {
                        HStack {
                            Text("发现共享")
                            if isDiscoveringShares {
                                Spacer()
                                ProgressView()
                            }
                        }
                    }
                    .disabled(isDiscoveringShares || settings.smb.host.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    if !discoveredShares.isEmpty {
                        Picker("已发现的共享", selection: $settings.smb.share) {
                            Text("请选择共享").tag("")
                            ForEach(discoveredShares, id: \.self) { share in
                                Text(share).tag(share)
                            }
                        }
                    }
                    if let shareDiscoveryError {
                        Text(shareDiscoveryError)
                            .font(.footnote)
                            .foregroundStyle(.red)
                    }
                    TextField("根目录（可选）", text: $settings.smb.rootPath)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .focused($focusedField, equals: .smbRootPath)
                    TextField("用户名", text: $settings.smb.username)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .textContentType(.username)
                        .focused($focusedField, equals: .smbUsername)
                    SecureField("密码", text: $settings.smbPassword)
                        .textContentType(.password)
                        .focused($focusedField, equals: .smbPassword)
                    TextField("域（可选）", text: $settings.smb.domain)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .focused($focusedField, equals: .smbDomain)
                }
                Section("字幕") {
                    CaptionDisplayControls(settings: settings)
                }
                Section("实时字幕（/v1/audio/transcriptions）") {
                    Toggle("启用", isOn: $settings.asr.enabled)
                    TextField("转写接口地址", text: $settings.asr.endpoint)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .keyboardType(.URL)
                        .textContentType(.URL)
                        .focused($focusedField, equals: .asrEndpoint)
                    TextField("模型名", text: $settings.asr.model)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .focused($focusedField, equals: .asrModel)
                    TextField("源语言（可选，如 ja、en，留空自动）", text: $settings.asr.language)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .focused($focusedField, equals: .asrLanguage)
                }
                Section("翻译（OpenAI 兼容）") {
                    Toggle("启用", isOn: $settings.translation.enabled)
                    TextField("API 地址（到 /v1）", text: $settings.translation.baseURL)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .keyboardType(.URL)
                        .textContentType(.URL)
                        .focused($focusedField, equals: .translationEndpoint)
                    SecureField("API Key（可选）", text: $settings.translationAPIKey)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .focused($focusedField, equals: .translationKey)
                        .onChange(of: settings.translationAPIKey) { _, _ in
                            translationModels = []
                            translationModelsError = nil
                        }
                    Button {
                        Task { await refreshTranslationModels() }
                    } label: {
                        HStack {
                            Text("刷新模型列表")
                            Spacer()
                            if isLoadingModels { ProgressView() }
                        }
                    }
                    .disabled(isLoadingModels)
                    if let error = translationModelsError {
                        Text(error).font(.footnote).foregroundStyle(.red)
                    }
                    if !translationModels.isEmpty {
                        Picker("模型", selection: $settings.translation.model) {
                            ForEach(translationModels, id: \.self) { id in
                                Text(id).tag(id)
                            }
                        }
                    }
                    TextField("模型名（可自定义）", text: $settings.translation.model)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .focused($focusedField, equals: .translationModel)
                    Toggle("关闭思考（disable thinking）", isOn: $settings.translation.disableThinking)
                }
                Section {
                    Button("恢复字幕与翻译默认值") {
                        settings.asr = ASRConfig()
                        settings.translation = TranslationConfig()
                    }
                } footer: {
                    Text("设置会自动保存；恢复默认值只重置字幕与翻译接口，不影响 SMB。")
                }
            }
            .navigationTitle("设置")
            .task {
                if translationModels.isEmpty, !app.settings.translation.baseURL.isEmpty {
                    await refreshTranslationModels()
                }
            }
            .scrollDismissesKeyboard(.interactively)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button { dismiss() } label: {
                        Image(systemName: "xmark")
                    }
                    .accessibilityLabel("关闭设置")
                    .buttonStyle(.glass)
                }
                ToolbarItemGroup(placement: .keyboard) {
                    Spacer()
                    Button("完成") { focusedField = nil }
                }
            }
            .task {
                if !settings.smb.host.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                   settings.smb.share.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    await discoverShares()
                }
            }
        }
    }

    @MainActor
    private func discoverShares() async {
        isDiscoveringShares = true
        shareDiscoveryError = nil
        let result = await app.settings.discoverShares()
        isDiscoveringShares = false
        switch result {
        case .success(let shares):
            discoveredShares = shares
            if shares.count == 1, let share = shares.first {
                app.settings.smb.share = share
            } else if shares.isEmpty {
                shareDiscoveryError = "未发现可访问的磁盘共享"
            }
        case .failure(let error):
            discoveredShares = []
            shareDiscoveryError = "共享发现失败：\(error.localizedDescription)"
        }
    }
}

struct CaptionDisplayControls: View {
    @Bindable var settings: AppSettings

    var body: some View {
        Group {
            VStack(alignment: .leading, spacing: 6) {
                Text("显示模式").accessibilityHidden(true)
                Picker("显示模式", selection: $settings.captionDisplayMode) {
                    Text("双语").tag(CaptionDisplayMode.bilingual)
                    Text("仅译文").tag(CaptionDisplayMode.translationOnly)
                    Text("仅原文").tag(CaptionDisplayMode.originalOnly)
                    Text("关闭").tag(CaptionDisplayMode.hidden)
                }
                .pickerStyle(.segmented)
            }
            slider("背景透明度", value: $settings.captionBackgroundTransparency,
                   in: 0...1, step: 0.01,
                   valueLabel: settings.captionBackgroundTransparency.formatted(.percent.precision(.fractionLength(0))))
            slider("译文字号", value: $settings.captionFontSize, in: 18...48, step: 2,
                   valueLabel: settings.captionFontSize.formatted(.number.precision(.fractionLength(0))))
            slider("原文字号", value: $settings.captionOriginalFontSize, in: 14...44, step: 2,
                   valueLabel: settings.captionOriginalFontSize.formatted(.number.precision(.fractionLength(0))))
        }
    }

    private func slider(_ title: String, value: Binding<Double>, in range: ClosedRange<Double>,
                        step: Double, valueLabel: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack {
                Text(title)
                Spacer()
                Text(valueLabel)
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
            }
            .accessibilityHidden(true)
            Slider(value: value, in: range, step: step)
                .accessibilityLabel(Text(title))
                .accessibilityValue(Text(valueLabel))
        }
    }
}
