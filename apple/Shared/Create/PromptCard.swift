import SwiftUI
import Translation
import UniformTypeIdentifiers
#if os(macOS)
import AppKit
#else
import UIKit
#endif

/// The description editor with its tools (history, saved, surprise, paste, clear), token count and presets
struct PromptCard: View {
    @Environment(CreateSession.self) private var session
    @Environment(PromptLibrary.self) private var prompts
    @Environment(PromptTokenCounter.self) private var tokenCounter
    @Environment(PromptEnhancer.self) private var enhancer
    @FocusState private var isFocused: Bool
    @State private var showingBrowser = false
    @State private var isPickingSettingsPicture = false

    var body: some View {
        @Bindable var session = session
        VStack(alignment: .leading, spacing: 12) {
            SectionHeader("Describe your image", symbol: "text.quote") {
                toolsRow
            }

            ZStack(alignment: .topLeading) {
                TextField("Describe the image…", text: $session.prompt, axis: .vertical)
                    .lineLimit(3...8)
                    .textFieldStyle(.plain)
                    .focused($isFocused)
                    .padding(14)
                    .background(.background.opacity(0.6), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 14, style: .continuous)
                            .strokeBorder(isFocused ? Theme.accent.opacity(0.7) : Color.primary.opacity(0.08), lineWidth: isFocused ? 1.5 : 1)
                    )
                    .forceLeftToRight()
                    .accessibilityLabel(Text("Description"))
                    #if os(iOS)
                    .toolbar {
                        ToolbarItemGroup(placement: .keyboard) {
                            Spacer()
                            Button("Done") { isFocused = false }
                        }
                    }
                    #endif
            }

            if enhancer.isAvailable, !session.usesMultilingual {
                magicPromptRow
            }

            HStack(alignment: .firstTextBaseline) {
                if session.usesMultilingual {
                    Text("Write in the language you picked below.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                } else {
                    Text("Write the description in English for the best results.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer(minLength: 8)
                if !session.usesMultilingual { tokenBadge }
            }

            if session.variationCount > 1 {
                variationsHint
            }

            if containsArabic, !session.usesMultilingual, !enhancer.isAvailable {
                if #available(iOS 18.0, macOS 15.0, *) {
                    TranslateToEnglishButton(text: session.prompt) { session.prompt = $0 }
                } else {
                    Label("This model reads English. Translate your description for better results.", systemImage: "character.bubble")
                        .font(.caption)
                        .foregroundStyle(.orange)
                }
            }

            if session.capabilities?.supportsMultilingual == true, session.capabilities?.family != .sdxl {
                multilingualRow
            }

            presetsRow
        }
        .card()
        .fileImporter(isPresented: $isPickingSettingsPicture, allowedContentTypes: [.png], allowsMultipleSelection: false) { result in
            if case .success(let urls) = result, let url = urls.first { session.loadSettings(fromPictureAt: url) }
        }
        .sheet(isPresented: $showingBrowser) {
            PromptBrowserView(
                tokenCount: session.usesMultilingual ? nil : { tokenCounter.count($0) },
                onUse: { session.prompt = $0 },
                onUseAndGenerate: { text in
                    session.prompt = text
                    // Ready: generate now. A model still loading: generate once it is ready (bounded wait, gives up if loading ends
                    // with no model). Otherwise only the prompt is set; the Create screen already explains why generating is unavailable.
                    if session.canGenerate {
                        Task { await session.generate() }
                    } else if session.isModelLoading {
                        Task { await session.generateWhenReady() }
                    }
                }
            )
        }
    }

    /// Arabic letters in the description (SD 1.x/2.x/XL's CLIP encoder only understands English)
    private var containsArabic: Bool {
        session.prompt.unicodeScalars.contains { (0x0600...0x06FF).contains($0.value) || (0x0750...0x077F).contains($0.value) }
    }

    /// Apple Intelligence rewrites a rough idea (any language) into a detailed English prompt
    private var magicPromptRow: some View {
        HStack(spacing: 10) {
            Button {
                if enhancer.isWorking {
                    enhancer.cancel()
                    return
                }
                enhancer.enhance(session.prompt) { result in
                    withAnimation(.snappy) {
                        session.prompt = result.prompt
                        if !result.negativePrompt.isEmpty {
                            session.negativePrompt = result.negativePrompt
                        }
                        if let style = result.styleID, PromptStyle.all.contains(where: { $0.id == style }) {
                            session.styleID = style
                        }
                    }
                } onError: { message in
                    session.errorMessage = message
                }
            } label: {
                HStack(spacing: 6) {
                    if enhancer.isWorking {
                        ProgressView().controlSize(.small)
                        Text("Writing… tap to stop")
                    } else {
                        Image(systemName: "wand.and.stars")
                        Text("Magic prompt")
                    }
                }
                .font(.subheadline.weight(.semibold))
                .padding(.horizontal, 14)
                .padding(.vertical, 8)
                .foregroundStyle(.white)
                .background(
                    LinearGradient(colors: [.purple, Theme.accent], startPoint: .leading, endPoint: .trailing),
                    in: Capsule()
                )
            }
            .buttonStyle(.plain)
            .disabled(session.trimmedPrompt.isEmpty && !enhancer.isWorking)
            .opacity(session.trimmedPrompt.isEmpty && !enhancer.isWorking ? 0.5 : 1)
            .accessibilityHint(Text("Rewrites your idea as a detailed English prompt with Apple Intelligence"))

            Text(containsArabic
                 ? "Write your idea in Arabic; Apple Intelligence writes the English prompt."
                 : "Type a rough idea; Apple Intelligence adds the details.")
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    /// Shown while the description has {a|b} choices, so it's clear what a batch will do with them
    private var variationsHint: some View {
        VStack(alignment: .leading, spacing: 2) {
            Label("Variations: \(session.variationCount). Each image uses a different one.", systemImage: "arrow.triangle.branch")
            if session.seed != nil {
                Text("The seed is fixed, so every option is tried on the same seed.")
            }
        }
        .font(.caption)
        .foregroundStyle(.secondary)
        .fixedSize(horizontal: false, vertical: true)
    }

    private var multilingualRow: some View {
        @Bindable var session = session
        return VStack(alignment: .leading, spacing: 6) {
            Toggle(isOn: $session.multilingual.animation(.snappy)) {
                Label("Write in another language", systemImage: "globe")
                    .font(.subheadline.weight(.medium))
            }
            if session.multilingual {
                Picker("Writing system", selection: $session.promptScript) {
                    ForEach(PromptScriptOption.allCases) { Text($0.title).tag($0) }
                }
                .font(.subheadline)
                Text("Uses Apple's on-device multilingual text encoder. The model reloads the first time.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
    }

    // MARK: Tools

    private var toolsRow: some View {
        HStack(spacing: 0) {
            Button {
                withAnimation(.snappy) { session.prompt = PromptLibrary.surprisePrompt() }
            } label: {
                Image(systemName: "dice").toolTarget()
            }
            .help(Text("Surprise me"))
            .accessibilityLabel(Text("Surprise me"))

            Button {
                showingBrowser = true
            } label: {
                Image(systemName: "books.vertical").toolTarget()
            }
            .help(Text("Browse prompts"))
            .accessibilityLabel(Text("Browse prompts"))

            Menu {
                Section("Saved") {
                    if prompts.saved.isEmpty {
                        Text("Tap the star to save a description")
                    }
                    ForEach(prompts.saved) { item in
                        Button {
                            session.prompt = item.prompt
                            session.negativePrompt = item.negativePrompt
                            session.styleID = item.styleID
                        } label: {
                            Label { Text(verbatim: item.prompt) } icon: { Image(systemName: "star") }
                        }
                    }
                }
                Section("Recent") {
                    if prompts.history.isEmpty {
                        Text("Nothing here yet")
                    }
                    ForEach(prompts.history.prefix(20), id: \.self) { item in
                        Button { session.prompt = item } label: { Text(verbatim: item) }
                    }
                }
                if !prompts.history.isEmpty {
                    Button("Clear history", role: .destructive) { prompts.clearHistory() }
                }
            } label: {
                Image(systemName: "clock.arrow.circlepath").toolTarget()
            }
            .menuIndicator(.hidden)
            .help(Text("Saved and recent descriptions"))
            .accessibilityLabel(Text("Saved and recent descriptions"))

            Button {
                if prompts.isSaved(session.prompt) {
                    prompts.unsave(prompt: session.prompt)
                } else {
                    prompts.save(prompt: session.prompt, negativePrompt: session.negativePrompt, styleID: session.styleID)
                }
            } label: {
                Image(systemName: prompts.isSaved(session.prompt) ? "star.fill" : "star")
                    .foregroundStyle(prompts.isSaved(session.prompt) ? Theme.accent : Color.primary)
                    .toolTarget()
            }
            .disabled(session.trimmedPrompt.isEmpty)
            .help(Text("Save this description"))
            .accessibilityLabel(Text(prompts.isSaved(session.prompt) ? "Remove from saved" : "Save this description"))

            Menu {
                Button {
                    #if os(macOS)
                    if let text = NSPasteboard.general.string(forType: .string) { session.prompt = text }
                    #else
                    if let text = UIPasteboard.general.string { session.prompt = text }
                    #endif
                } label: {
                    Label("Paste", systemImage: "doc.on.clipboard")
                }
                Button {
                    PlatformActions.copy(session.prompt)
                } label: {
                    Label("Copy", systemImage: "doc.on.doc")
                }
                .disabled(session.trimmedPrompt.isEmpty)
                Divider()
                Button {
                    // Appended rather than inserted: the field doesn't tell us where the cursor is
                    let needsSpace = !session.prompt.isEmpty && !session.prompt.hasSuffix(" ")
                    session.prompt += (needsSpace ? " " : "") + PromptVariants.example
                } label: {
                    Label("Add choices like {red|blue}", systemImage: "arrow.triangle.branch")
                }
                Button {
                    isPickingSettingsPicture = true
                } label: {
                    Label("Read settings from a picture…", systemImage: "doc.viewfinder")
                }
                Divider()
                Button(role: .destructive) {
                    session.prompt = ""
                } label: {
                    Label("Clear", systemImage: "xmark.circle")
                }
                .disabled(session.prompt.isEmpty)
            } label: {
                Image(systemName: "ellipsis.circle").toolTarget()
            }
            .menuIndicator(.hidden)
            .accessibilityLabel(Text("More"))
        }
        .buttonStyle(.borderless)
        .menuStyle(.borderlessButton)
        .fixedSize()
        .font(.body)
    }

    @ViewBuilder
    private var tokenBadge: some View {
        if let count = tokenCounter.count(session.effectivePrompt) {
            let over = count > PromptTokenCounter.limit
            HStack(spacing: 4) {
                if over { Image(systemName: "exclamationmark.triangle.fill") }
                Text(verbatim: "\(count)/\(PromptTokenCounter.limit)")
            }
            .font(.caption.monospacedDigit())
            .foregroundStyle(over ? Color.orange : Color.secondary)
            .forceLeftToRight()
            .help(over ? Text("The model only reads the first 75 tokens. Words after that are ignored.") : Text("Tokens used (the model reads up to 75)"))
            .accessibilityLabel(over ? Text("Too long: \(count) of 75 tokens") : Text("\(count) of 75 tokens"))
        }
    }

    private var presetsRow: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                Chip(title: "Today's idea", symbol: "sun.max", isSelected: session.prompt == PromptLibrary.dailyIdea) {
                    withAnimation(.snappy) { session.prompt = PromptLibrary.dailyIdea }
                }
                ForEach(PromptPreset.all) { preset in
                    Chip(title: preset.title, symbol: preset.symbol, isSelected: session.prompt == preset.prompt) {
                        withAnimation(.snappy) { session.prompt = preset.prompt }
                    }
                }
            }
            .padding(.vertical, 2)
            .padding(.horizontal, 6)
        }
        .padding(.horizontal, -6)
        .horizontalScrollFade()
    }
}


/// Translates the description to English on device with Apple's Translation framework.
/// The first use may ask to download the Arabic and English languages.
@available(iOS 18.0, macOS 15.0, *)
private struct TranslateToEnglishButton: View {
    let text: String
    let onTranslated: (String) -> Void

    @State private var configuration: TranslationSession.Configuration?
    @State private var isTranslating = false
    @State private var failed = false

    var body: some View {
        HStack(spacing: 8) {
            Button {
                failed = false
                isTranslating = true
                if configuration == nil {
                    configuration = TranslationSession.Configuration(
                        source: Locale.Language(identifier: "ar"),
                        target: Locale.Language(identifier: "en")
                    )
                } else {
                    configuration?.invalidate()
                }
            } label: {
                if isTranslating {
                    ProgressView().controlSize(.small)
                } else {
                    Label("Translate to English", systemImage: "character.bubble")
                }
            }
            .adaptiveGlassButtonStyle()
            .disabled(isTranslating)
            if failed {
                Text("Translation isn't available right now.")
                    .font(.caption)
                    .foregroundStyle(.orange)
            } else {
                Text("The model reads English best.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .translationTask(configuration) { session in
            defer { isTranslating = false }
            do {
                let response = try await session.translate(text)
                onTranslated(response.targetText)
            } catch {
                failed = true
            }
        }
    }
}

private extension View {
    /// Icon buttons get the full 44 pt touch area Apple recommends, without looking bigger
    func toolTarget() -> some View {
        frame(minWidth: 44, minHeight: 44).contentShape(Rectangle())
    }
}
