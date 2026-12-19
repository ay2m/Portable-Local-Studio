import SwiftUI
import AVKit
import PhotosUI
import UniformTypeIdentifiers

/// A picked video, copied out of the photo library into a temporary file
struct PickedVideo: Transferable {
    let url: URL

    static var transferRepresentation: some TransferRepresentation {
        FileRepresentation(contentType: .movie) { video in
            SentTransferredFile(video.url)
        } importing: { received in
            let ext = received.file.pathExtension.isEmpty ? "mov" : received.file.pathExtension
            let copy = FileManager.default.temporaryDirectory
                .appendingPathComponent("VideoSources", isDirectory: true)
            try? FileManager.default.createDirectory(at: copy, withIntermediateDirectories: true)
            let destination = copy.appendingPathComponent("\(UUID().uuidString).\(ext)")
            try FileManager.default.copyItem(at: received.file, to: destination)
            return PickedVideo(url: destination)
        }
    }
}

/// Video to video (restyle every frame) and video to image (take a frame into Create)
struct VideoStudioView: View {
    @Environment(VideoStudio.self) private var studio
    @Environment(ImageGenerator.self) private var generator
    @Environment(CreateSession.self) private var session
    @Environment(GalleryStore.self) private var gallery
    @Environment(ModelStore.self) private var store
    @Environment(AppRouter.self) private var router

    @State private var videoItem: PhotosPickerItem?
    @State private var isPickingFile = false
    @State private var message: String?
    @State private var savedToPhotos = false

    var body: some View {
        @Bindable var studio = studio
        ScrollView {
            VStack(spacing: 16) {
                if generator.loadedModel == nil {
                    noModelCard
                }
                sourceCard
                if studio.sourceURL != nil {
                    frameCard
                    restyleCard
                    renderCard
                }
                if let url = studio.outputURL {
                    resultCard(url)
                }
            }
            .padding(16)
            .frame(maxWidth: 760)
            .frame(maxWidth: .infinity)
        }
        .background(Theme.backdrop)
        .navigationTitle(Text("Video"))
        .onChange(of: videoItem) { _, item in
            guard let item else { return }
            Task {
                do {
                    if let picked = try await item.loadTransferable(type: PickedVideo.self) {
                        try await studio.use(picked.url)
                    }
                } catch {
                    message = error.localizedDescription
                }
                videoItem = nil
            }
        }
        .fileImporter(isPresented: $isPickingFile, allowedContentTypes: [.movie, .video, .mpeg4Movie, .quickTimeMovie], allowsMultipleSelection: false) { result in
            if case .success(let urls) = result, let url = urls.first { Task { await studio.loadVideo(from: url) } }
        }
        .alert(String(localized: "Video"), isPresented: Binding(get: { message != nil }, set: { if !$0 { message = nil } })) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(verbatim: message ?? "")
        }
        #if os(iOS)
        .sensoryFeedback(.success, trigger: savedToPhotos)
        #endif
    }

    // MARK: Cards

    private var noModelCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            SectionHeader("No model loaded", symbol: "cpu")
            Text("Video restyling uses the same model as Create. Load one with image-to-image in Models.")
                .font(.callout)
                .foregroundStyle(.secondary)
            Button("Open Models") { router.section = .models }
                .buttonStyle(.bordered)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .card()
    }

    private var sourceCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            SectionHeader("Video", symbol: "film") {
                if studio.sourceURL != nil, !studio.isRendering {
                    Button(role: .destructive) {
                        withAnimation(.snappy) { studio.clearSource() }
                    } label: {
                        Label("Remove video", systemImage: "xmark.circle.fill").labelStyle(.iconOnly)
                    }
                    .buttonStyle(.borderless)
                }
            }
            if studio.isLoadingSource {
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small)
                    Text("Opening the video…").foregroundStyle(.secondary)
                }
            } else if studio.sourceURL == nil {
                Text("Pick a short clip. Each frame is repainted in the style you describe; a few seconds works best.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
            if !studio.isRendering {
                let pickerTitle: LocalizedStringKey = studio.sourceURL == nil ? "Choose a video" : "Choose another"
                HStack(spacing: 10) {
                    PhotosPicker(selection: $videoItem, matching: .videos) {
                        Label(pickerTitle, systemImage: "photo.badge.plus")
                    }
                    Button { isPickingFile = true } label: {
                        Label("From a file…", systemImage: "folder")
                    }
                }
                .adaptiveGlassButtonStyle()
            }
            if studio.sourceURL != nil {
                Text("\(Format.duration(studio.sourceDuration)) · \(studio.sourceHasAudio ? String(localized: "with sound") : String(localized: "no sound"))")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .card()
    }

    /// Video to image: scrub to a frame and send it to Create
    private var frameCard: some View {
        @Bindable var studio = studio
        return VStack(alignment: .leading, spacing: 12) {
            SectionHeader("Take a frame", symbol: "photo")
            ZStack {
                RoundedRectangle(cornerRadius: Theme.smallCornerRadius, style: .continuous).fill(.quaternary)
                if let frame = studio.scrubFrame {
                    Image(decorative: frame, scale: 1)
                        .resizable()
                        .scaledToFit()
                        .clipShape(RoundedRectangle(cornerRadius: Theme.smallCornerRadius, style: .continuous))
                } else {
                    ProgressView()
                }
            }
            .frame(maxHeight: 320)
            Slider(value: $studio.scrubTime, in: 0...max(studio.sourceDuration - 0.05, 0.05)) {
                Text("Position")
            } onEditingChanged: { editing in
                if !editing { Task { await studio.updateScrubFrame() } }
            }
            .disabled(studio.isRendering)
            Text(verbatim: Format.duration(studio.scrubTime)).font(.caption.monospacedDigit()).foregroundStyle(.secondary)
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 150), spacing: 8)], spacing: 8) {
                Button {
                    sendFrame { session.useAsBase($0) }
                } label: {
                    Label("Use as base image", systemImage: "photo.on.rectangle").frame(maxWidth: .infinity)
                }
                Button {
                    sendFrame { session.guideImage = $0 }
                } label: {
                    Label("Use as ControlNet guide", systemImage: "point.topleft.down.to.point.bottomright.curvepath").frame(maxWidth: .infinity)
                }
                Button {
                    Task {
                        guard let frame = await studio.currentFrameForCreate() else { return }
                        do {
                            try gallery.saveEdited(frame, from: nil, edit: "videoFrame")
                            message = String(localized: "The frame was saved to the Gallery.")
                        } catch {
                            message = error.localizedDescription
                        }
                    }
                } label: {
                    Label("Save frame", systemImage: "square.and.arrow.down").frame(maxWidth: .infinity)
                }
            }
            .buttonStyle(.bordered)
            .disabled(studio.isRendering)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .card()
    }

    private var restyleCard: some View {
        @Bindable var studio = studio
        return VStack(alignment: .leading, spacing: 14) {
            SectionHeader("Restyle the video", symbol: "wand.and.stars")
            TextField("Describe the new look, for example: watercolor painting, soft light", text: $studio.prompt, axis: .vertical)
                .lineLimit(2...5)
                .textFieldStyle(.roundedBorder)
            if session.style.id != PromptStyle.none.id {
                HStack(spacing: 4) {
                    Text("Your style from Create is added too:")
                    Text(session.style.title).fontWeight(.semibold)
                }
                .font(.caption)
                .foregroundStyle(.secondary)
            }
            LabeledSlider(title: "Change", value: $studio.strength, range: 0.2...0.8, step: 0.05,
                          hint: "Low keeps the video; high follows your description more but flickers more.") {
                Text(verbatim: "\(Int(studio.strength * 100))%")
            }
            LabeledSlider(title: "Length", value: $studio.maxSeconds, range: 1...max(1, min(30, studio.sourceDuration.rounded(.up))), step: 1) {
                Text(verbatim: Format.duration(min(studio.maxSeconds, studio.sourceDuration)))
            }
            LabeledSlider(title: "Steps", value: Binding(get: { Double(studio.steps) }, set: { studio.steps = Int($0) }), range: 8...40, step: 1) {
                Text(verbatim: "\(studio.steps)")
            }
            HStack {
                Text("Frames per second").font(.subheadline.weight(.medium))
                Spacer()
                Picker("Frames per second", selection: $studio.framesPerSecond) {
                    Text(verbatim: "4").tag(4)
                    Text(verbatim: "8").tag(8)
                    Text(verbatim: "12").tag(12)
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .fixedSize()
            }
            smoothRow
            if studio.sourceHasAudio {
                Toggle("Keep the sound", isOn: $studio.keepAudio)
            }
            if let name = session.controlNetName, generator.loadedModel?.capabilities.controlNets.contains(name) == true {
                Toggle(isOn: $studio.useControlNet) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Keep shapes with ControlNet")
                        Text("Uses \(ControlNetCard.displayName(name)) from Create, made from each frame.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
            }
            HStack {
                Text("Seed").font(.subheadline.weight(.medium))
                Spacer()
                TextField("Random", text: $studio.seedText)
                    .multilineTextAlignment(.trailing)
                    .frame(maxWidth: 140)
                    #if os(iOS)
                    .keyboardType(.numberPad)
                    #endif
            }
            Text("\(studio.frameCount) frames to paint · \(studio.smooth && studio.canSmooth ? studio.frameCount * 2 - 1 : studio.frameCount) in the video · \(generator.loadedModel?.capabilities.sizeLabel ?? "") (center crop)")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .disabled(studio.isRendering)
        .frame(maxWidth: .infinity, alignment: .leading)
        .card()
    }

    @ViewBuilder
    private var smoothRow: some View {
        @Bindable var studio = studio
        if studio.canSmooth {
            Toggle(isOn: $studio.smooth) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Smooth motion (RIFE)")
                    Text("Adds an in-between frame after each painted frame: twice the frame rate.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
        } else if ImageTool.interpolate.isAvailableOnThisSystem, let item = StoreItem.tool(.interpolate) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Smooth motion (RIFE)")
                    Text("Get the \(item.sizeLabel) tool to double the frame rate.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                if let download = store.downloads[item.id] {
                    ProgressView(value: download.fraction).frame(width: 60)
                } else {
                    Button("Get") { store.install(item) }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                }
            }
        }
    }

    private var renderCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            if studio.isRendering {
                HStack(alignment: .top, spacing: 14) {
                    if let frame = studio.latestFrame {
                        Image(decorative: frame, scale: 1)
                            .resizable()
                            .scaledToFill()
                            .frame(width: 96, height: 96)
                            .clipShape(RoundedRectangle(cornerRadius: Theme.smallCornerRadius, style: .continuous))
                    }
                    VStack(alignment: .leading, spacing: 6) {
                        Text(statusText).font(.subheadline.weight(.medium))
                        if case .rendering(let frame, let total) = studio.phase, total > 0 {
                            ProgressView(value: Double(frame), total: Double(total))
                            if let started = studio.startedAt, frame > 0 {
                                let perFrame = Date().timeIntervalSince(started) / Double(frame)
                                Text("About \(Format.duration(perFrame * Double(total - frame))) left")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                        } else {
                            ProgressView()
                        }
                    }
                }
                Button(role: .destructive) {
                    studio.stop()
                } label: {
                    Label("Stop", systemImage: "stop.fill").frame(maxWidth: .infinity)
                }
                .buttonStyle(.bordered)
                .controlSize(.large)
            } else {
                Button {
                    studio.render()
                } label: {
                    Label("Restyle video", systemImage: "film.stack")
                }
                .buttonStyle(.primary)
                .disabled(!studio.canRender)
                if case .failed(let text) = studio.phase {
                    Label(text, systemImage: "exclamationmark.triangle")
                        .font(.callout)
                        .foregroundStyle(.orange)
                }
                Text("Keep the app open while it works. Each frame takes about as long as one picture.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .card()
    }

    private func resultCard(_ url: URL) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            SectionHeader("Your video", symbol: "play.rectangle")
            VideoPlayer(player: AVPlayer(url: url))
                .aspectRatio(1, contentMode: .fit)
                .clipShape(RoundedRectangle(cornerRadius: Theme.smallCornerRadius, style: .continuous))
                .id(url)
            HStack(spacing: 10) {
                ShareLink(item: url) {
                    Label("Share", systemImage: "square.and.arrow.up")
                }
                #if os(iOS)
                Button {
                    Task {
                        do {
                            try await PlatformActions.saveVideoToPhotos(fileURL: url)
                            savedToPhotos.toggle()
                        } catch {
                            message = error.localizedDescription
                        }
                    }
                } label: {
                    Label("Save to Photos", systemImage: "photo.badge.arrow.down")
                }
                #else
                Button {
                    PlatformActions.revealInFinder(url)
                } label: {
                    Label("Show in Finder", systemImage: "folder")
                }
                #endif
            }
            .buttonStyle(.bordered)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .card()
    }

    // MARK: Helpers

    private var statusText: LocalizedStringKey {
        switch studio.phase {
        case .preparing: return "Getting the model ready…"
        case .rendering(let frame, let total): return "Painting frame \(min(frame + 1, total)) of \(total)…"
        case .finishing: return "Writing the video…"
        default: return ""
        }
    }

    private func sendFrame(_ use: @escaping (CGImage) -> Void) {
        Task {
            guard let frame = await studio.currentFrameForCreate() else { return }
            use(frame)
            router.section = .create
        }
    }
}
