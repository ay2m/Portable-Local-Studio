import SwiftUI

/// Steps, guidance, seed, batch size, sampler and things to avoid
struct OptionsCard: View {
    @Environment(CreateSession.self) private var session
    @AppStorage("create.optionsExpanded") private var isExpanded = false

    var body: some View {
        @Bindable var session = session
        VStack(alignment: .leading, spacing: 14) {
            Button {
                withAnimation(.snappy) { isExpanded.toggle() }
            } label: {
                HStack {
                    SectionHeader("More options", symbol: "slider.horizontal.3")
                    summary
                    Image(systemName: "chevron.down")
                        .font(.footnote.weight(.semibold))
                        .rotationEffect(.degrees(isExpanded ? 180 : 0))
                        .foregroundStyle(.secondary)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityValue(Text(isExpanded ? "Expanded" : "Collapsed"))

            // Quick choices stay visible even when collapsed
            HStack(spacing: 8) {
                ForEach(QualityPreset.allCases) { preset in
                    Chip(title: preset.title, symbol: preset.symbol, isSelected: session.steps == preset.rawValue) {
                        withAnimation(.snappy) { session.steps = preset.rawValue }
                    }
                }
                Spacer(minLength: 0)
            }

            batchRow

            if isExpanded {
                VStack(alignment: .leading, spacing: 16) {
                    Divider()
                    negativeField
                    LabeledSlider(title: "Steps", value: Binding(get: { Double(session.steps) }, set: { session.steps = Int($0.rounded()) }),
                                  range: 5...60, step: 1, hint: "More steps add detail but take longer. 20 is a good start.") {
                        Text(verbatim: "\(session.steps)")
                    }
                    LabeledSlider(title: "Guidance", value: $session.guidance, range: 1...15, step: 0.5,
                                  hint: "Higher sticks closer to your description; lower is more creative.") {
                        Text(session.guidance, format: .number.precision(.fractionLength(1)))
                    }
                    seedRow
                    if session.capabilities?.hasRefiner == true { refinerSection }
                    labeledPicker("Sampler") {
                        Picker("Sampler", selection: $session.sampler) {
                            ForEach(SamplerOption.allCases) { Text($0.title).tag($0) }
                        }
                    }
                    labeledPicker("Seed compatibility") {
                        Picker("Seed compatibility", selection: $session.rng) {
                            ForEach(RNGOption.allCases) { Text($0.title).tag($0) }
                        }
                    }
                    Text("Choose PyTorch to recreate a picture from a PC tool with the same seed.")
                        .font(.caption).foregroundStyle(.secondary)
                    HStack {
                        Spacer()
                        Button("Reset to defaults", role: .destructive) {
                            withAnimation(.snappy) { session.resetAdvanced() }
                        }
                        .buttonStyle(.borderless)
                        .font(.subheadline)
                    }
                }
                .transition(.opacity.combined(with: .move(edge: .top)))
            }
        }
        .card()
    }

    /// Outside a Form, menu pickers show only their value, so put the title next to it
    private func labeledPicker<P: View>(_ title: LocalizedStringKey, @ViewBuilder picker: () -> P) -> some View {
        ViewThatFits(in: .horizontal) {
            HStack {
                Text(title).font(.subheadline.weight(.medium))
                Spacer(minLength: 8)
                picker().labelsHidden().fixedSize()
            }
            VStack(alignment: .leading, spacing: 4) {
                Text(title).font(.subheadline.weight(.medium))
                picker().labelsHidden()
            }
        }
    }

    /// SDXL refiner: a second UNet that takes over for the final steps to sharpen detail
    private var refinerSection: some View {
        @Bindable var session = session
        return VStack(alignment: .leading, spacing: 8) {
            Toggle(isOn: $session.useRefiner) {
                Text("Refine the details").font(.subheadline.weight(.medium))
            }
            if session.useRefiner {
                LabeledSlider(title: "Refiner starts at", value: $session.refinerStart, range: 0.5...0.95, step: 0.05,
                              hint: "The refiner sharpens the last part of the steps. Later means a lighter touch.") {
                    Text(session.refinerStart, format: .percent.precision(.fractionLength(0)))
                }
            }
        }
    }

    private var summary: some View {
        Text(verbatim: "\(session.steps) · \(session.guidance.formatted(.number.precision(.fractionLength(1)))) · \(session.sampler.displayName)")
            .font(.caption.monospacedDigit())
            .foregroundStyle(.secondary)
            .forceLeftToRight()
            .lineLimit(1)
    }

    private var batchRow: some View {
        @Bindable var session = session
        return Stepper(value: $session.batchCount, in: 1...8) {
            HStack {
                Label("Images", systemImage: "square.stack")
                    .font(.subheadline.weight(.medium))
                Spacer()
                Text(verbatim: "\(session.batchCount)")
                    .font(.subheadline.monospacedDigit())
                    .foregroundStyle(.secondary)
            }
        }
        .accessibilityValue(Text(verbatim: "\(session.batchCount)"))
    }

    private var negativeField: some View {
        @Bindable var session = session
        return VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text("Things to avoid").font(.subheadline.weight(.medium))
                Spacer()
                if session.negativePrompt != DefaultValue.negativePrompt {
                    Button("Default") { session.negativePrompt = DefaultValue.negativePrompt }
                        .buttonStyle(.borderless)
                        .font(.caption)
                }
            }
            TextField("blurry, low quality…", text: $session.negativePrompt, axis: .vertical)
                .lineLimit(1...4)
                .textFieldStyle(.roundedBorder)
                .forceLeftToRight()
        }
    }

    private var seedRow: some View {
        @Bindable var session = session
        return VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 10) {
                Text("Seed").font(.subheadline.weight(.medium))
                TextField("Random", text: $session.seedText)
                    .textFieldStyle(.roundedBorder)
                    .frame(maxWidth: 180)
                    .forceLeftToRight()
                    #if os(iOS)
                    .keyboardType(.numberPad)
                    #endif
                Button {
                    session.seedText = String(UInt32.random(in: 0...UInt32.max))
                } label: {
                    Image(systemName: "dice")
                }
                .buttonStyle(.borderless)
                .help(Text("Pick a random seed"))
                .accessibilityLabel(Text("Pick a random seed"))
                if !session.seedText.isEmpty {
                    Button("Random") { session.randomizeSeed() }
                        .buttonStyle(.borderless)
                }
            }
            Toggle(isOn: $session.lockSeed) {
                Text("Keep the same seed").font(.subheadline)
            }
            Text("The same seed and settings give the same picture, so you can tweak the description step by step.")
                .font(.caption).foregroundStyle(.secondary)
        }
    }
}
