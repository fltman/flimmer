import SwiftUI
import SparkKit

/// The prompt bar's secondary options, opened from "Fler alternativ".
///
/// Image mode: negative prompt, the user's own styles and the camera bag. Video mode: how much
/// the clip should move. Nothing here generates anything; it only changes what the bar's send
/// button will send.
struct PromptOptionsPopover: View {
    @Bindable var model: PromptBarModel

    var body: some View {
        Group {
            switch model.mode {
            case .image:
                // Three sections don't fit every screen; a popover needs a definite height to scroll.
                ScrollView {
                    VStack(alignment: .leading, spacing: 16) {
                        NegativePromptSection(model: model)
                        Divider()
                        CustomStylesSection(model: model)
                        Divider()
                        CameraBagSection(model: model)
                    }
                    .padding(16)
                }
                .frame(height: 520)
            case .video:
                MotionSection(model: model)
                    .padding(16)
            }
        }
        .frame(width: 380)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("promptOptions")
    }
}

/// The history a removal here is a step in: the one in front of the popover's window (the
/// router follows a popover to the window it is shown from, `UndoScopeRouter`).
@MainActor private var promptOptionsUndo: UndoManager? {
    let window = NSApp.keyWindow
    return UndoScopeRouter.manager(for: window) ?? window?.undoManager
}

private struct SectionTitle: View {
    let title: String
    let systemImage: String

    var body: some View {
        Label(title, systemImage: systemImage)
            .font(.headline)
            .accessibilityAddTraits(.isHeader)
    }
}

// MARK: Negative prompt

private struct NegativePromptSection: View {
    @Bindable var model: PromptBarModel

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            SectionTitle(title: L("promptInfo.negative"), systemImage: "minus.circle")
            if model.supportsNegativePrompt {
                // action: prompt.negativPrompt
                TextField(L("promptInfo.negative"), text: $model.negativePrompt, prompt: Text(L("promptOptions.negative.placeholder")),
                          axis: .vertical)
                    .followsAccessibilityValue($model.negativePrompt)
                    .labelsHidden()
                    .textFieldStyle(.roundedBorder)
                    .lineLimit(1...3)
                    .accessibilityIdentifier("promptOptions.negativePrompt")
                Text(L("promptOptions.negative.note"))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            } else {
                Text(model.imageModel.map { L("promptOptions.negative.unsupported", $0.name) }
                     ?? L("promptOptions.chooseImageModel"))
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}

// MARK: Own styles

private struct CustomStylesSection: View {
    @Bindable var model: PromptBarModel
    @State private var name = ""
    @State private var keywords = ""

    private var canSave: Bool {
        !name.trimmingCharacters(in: .whitespaces).isEmpty && !keywords.trimmingCharacters(in: .whitespaces).isEmpty
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            SectionTitle(title: L("promptBar.style.custom"), systemImage: "paintpalette")
            if model.customStyles.isEmpty {
                Text(L("promptOptions.styles.note"))
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            ForEach(model.customStyles) { style in
                let isSelected = model.stylePresetID == style.id
                HStack(spacing: 8) {
                    // action: prompt.valjaEllerAvmarkeraEgenStil
                    Button {
                        model.stylePresetID = isSelected ? nil : style.id
                    } label: {
                        HStack(spacing: 8) {
                            Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                                .foregroundStyle(isSelected ? AnyShapeStyle(Color.sparkAccent) : AnyShapeStyle(.secondary))
                            VStack(alignment: .leading, spacing: 1) {
                                Text(style.name)
                                Text(Self.keywords(of: style))
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                            }
                            Spacer(minLength: 0)
                        }
                        .contentShape(.rect)
                    }
                    .buttonStyle(.plain)
                    .help(Self.keywords(of: style))
                    .accessibilityLabel(style.name)
                    .accessibilityValue(isSelected ? L("common.selected") : L("promptOptions.notSelected"))
                    .accessibilityHint(L("promptOptions.style.hint"))
                    // action: prompt.taBortEgenStil
                    Button { model.removeStyle(style.id, undoManager: promptOptionsUndo) } label: { Image(systemName: "trash") }
                        .buttonStyle(.borderless)
                        .help(L("promptOptions.style.delete", style.name))
                        .accessibilityLabel(L("promptOptions.style.delete", style.name))
                }
            }
            TextField(L("promptOptions.style.name"), text: $name, prompt: Text(L("promptOptions.style.name.placeholder")))
                .followsAccessibilityValue($name)
                .labelsHidden()
                .textFieldStyle(.roundedBorder)
                .accessibilityIdentifier("promptOptions.styleName")
            TextField(L("promptOptions.style.words"), text: $keywords, prompt: Text(L("promptOptions.style.words.placeholder")), axis: .vertical)
                .followsAccessibilityValue($keywords)
                .labelsHidden()
                .textFieldStyle(.roundedBorder)
                .lineLimit(1...3)
                .accessibilityIdentifier("promptOptions.styleKeywords")
            // action: prompt.sparaNyEgenStil
            Button(L("promptOptions.style.save"), systemImage: "plus") {
                if model.addStyle(name: name, keywords: keywords) {
                    name = ""
                    keywords = ""
                }
            }
            .disabled(!canSave)
            .help(canSave ? L("promptOptions.style.save.help") : L("promptOptions.style.save.incomplete"))
            .accessibilityIdentifier("promptOptions.saveStyle")
        }
    }

    /// The suffix without its leading ", ".
    private static func keywords(of style: StylePreset) -> String {
        String(style.promptSuffix.drop { $0 == "," || $0 == " " })
    }
}

// MARK: Camera bag

private struct CameraBagSection: View {
    @Bindable var model: PromptBarModel
    @State private var presetName = ""
    @State private var newType = ""
    @State private var newLens = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            SectionTitle(title: L("promptOptions.cameraBag"), systemImage: "camera")
            // action: prompt.kameraPaAv
            Toggle(L("promptOptions.camera.toggle"), isOn: $model.cameraEnabled)
                .accessibilityIdentifier("promptOptions.cameraEnabled")
            Text(model.cameraEnabled ? L("promptOptions.camera.added", String(model.camera.promptSuffix.dropFirst(2)))
                                     : L("promptOptions.camera.off"))
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            if !model.cameraPresets.isEmpty {
                VStack(alignment: .leading, spacing: 4) {
                    Text(L("promptOptions.presets")).font(.subheadline).foregroundStyle(.secondary)
                    ForEach(model.cameraPresets) { preset in
                        HStack(spacing: 8) {
                            // action: prompt.anvandaKameraforval
                            Button { model.applyCameraPreset(preset) } label: {
                                Label(preset.name, systemImage: "chevron.right")
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .contentShape(.rect)
                            }
                            .buttonStyle(.plain)
                            .help(L("promptOptions.preset.use", preset.settings.summary))
                            .accessibilityHint(L("promptOptions.preset.use.hint", preset.settings.summary))
                            // action: prompt.taBortKameraforval
                            Button { model.removeCameraPreset(preset.id, undoManager: promptOptionsUndo) } label: { Image(systemName: "trash") }
                                .buttonStyle(.borderless)
                                .help(L("promptOptions.preset.delete", preset.name))
                                .accessibilityLabel(L("promptOptions.preset.delete", preset.name))
                        }
                    }
                }
            }

            // action: prompt.valjaKameratyp, prompt.laggaTillKameratyp, prompt.taBortKameratyp
            Group {
                choice(L("promptOptions.camera"), selection: $model.camera.cameraType, options: model.cameraTypes,
                       isCustom: model.cameraTypeIsCustom, remove: { model.removeSelectedCameraType(undoManager: promptOptionsUndo) },
                       newName: $newType, addPrompt: L("promptOptions.cameraType.own"), addPlaceholder: L("promptOptions.cameraType.own.placeholder"),
                       addSpoken: L("promptOptions.cameraType.add"), add: { model.addCameraType(newType); newType = "" },
                       // action: prompt.valjaObjektiv, prompt.laggaTillObjektiv, prompt.taBortObjektiv
                       identifier: "promptOptions.cameraType")
                choice(L("promptOptions.lens"), selection: $model.camera.lens, options: model.lenses,
                       isCustom: model.lensIsCustom, remove: { model.removeSelectedLens(undoManager: promptOptionsUndo) },
                       newName: $newLens, addPrompt: L("promptOptions.lens.own"), addPlaceholder: L("promptOptions.lens.own.placeholder"),
                       addSpoken: L("promptOptions.lens.add"), add: { model.addLens(newLens); newLens = "" },
                       identifier: "promptOptions.lens")

                VStack(alignment: .leading, spacing: 2) {
                    LabeledContent(L("promptOptions.aperture")) { Text(verbatim: "f/\(model.camera.apertureText)").monospacedDigit() }
                    // action: prompt.blandare
                    Slider(value: $model.camera.aperture, in: CameraSettings.apertureRange, step: 0.1) {
                        Text(L("promptOptions.aperture"))
                    } minimumValueLabel: {
                        Text("f/1.2").font(.caption).foregroundStyle(.secondary)
                    } maximumValueLabel: {
                        Text("f/22").font(.caption).foregroundStyle(.secondary)
                    }
                    .labelsHidden()
                    .help(L("promptOptions.aperture.help"))
                    .accessibilityValue("f/\(model.camera.apertureText)")
                    .accessibilityIdentifier("promptOptions.aperture")
                }

                VStack(alignment: .leading, spacing: 2) {
                    LabeledContent(L("promptOptions.focalLength")) { Text(verbatim: "\(model.camera.focalLength) mm").monospacedDigit() }
                    // action: prompt.brannvidd
                    Slider(value: Binding(get: { Double(model.camera.focalLength) },
                                          set: { model.camera.focalLength = Int($0.rounded()) }),
                           in: CameraSettings.focalLengthRange, step: 1) {
                        Text(L("promptOptions.focalLength"))
                    } minimumValueLabel: {
                        Text("14").font(.caption).foregroundStyle(.secondary)
                    } maximumValueLabel: {
                        Text("200").font(.caption).foregroundStyle(.secondary)
                    }
                    .labelsHidden()
                    .help(L("promptOptions.focalLength.help"))
                    .accessibilityValue(L("promptOptions.focalLength.spoken", count: model.camera.focalLength))
                    .accessibilityIdentifier("promptOptions.focalLength")
                }

                HStack(spacing: 8) {
                    TextField(L("promptOptions.preset.name"), text: $presetName, prompt: Text(L("promptOptions.preset.saveAs")))
                        .followsAccessibilityValue($presetName)
                        .labelsHidden()
                        .textFieldStyle(.roundedBorder)
                        .onSubmit(savePreset)
                        .accessibilityIdentifier("promptOptions.cameraPresetName")
                    // action: prompt.sparaKameraforval
                    Button(L("common.save"), action: savePreset)
                        .disabled(presetName.trimmingCharacters(in: .whitespaces).isEmpty)
                        .help(L("promptOptions.preset.save.help"))
                        .accessibilityLabel(L("promptOptions.preset.save.spoken"))
                }
            }
            .disabled(!model.cameraEnabled)
        }
    }

    private func savePreset() {
        if model.saveCameraPreset(name: presetName) { presetName = "" }
    }

    /// A menu of the built-in and own alternatives, a field to add an own one, and (when an
    /// own one is selected) a button to remove it.
    private func choice(_ title: String, selection: Binding<String>, options: [String], isCustom: Bool,
                        remove: @escaping () -> Void, newName: Binding<String>, addPrompt: String, addPlaceholder: String, addSpoken: String,
                        add: @escaping () -> Void, identifier: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 8) {
                // action: prompt.valjaKameratyp, prompt.valjaObjektiv
                Picker(title, selection: selection) {
                    ForEach(options, id: \.self) { Text($0).tag($0) }
                }
                .accessibilityIdentifier(identifier)
                if isCustom {
                    // action: prompt.taBortKameratyp, prompt.taBortObjektiv
                    Button(action: remove) { Image(systemName: "trash") }
                        .buttonStyle(.borderless)
                        .help(L("promptOptions.removeFromList", selection.wrappedValue))
                        .accessibilityLabel(L("promptOptions.removeFromList", selection.wrappedValue))
                }
            }
            HStack(spacing: 8) {
                TextField(addPrompt, text: newName, prompt: Text(addPlaceholder))
                    .followsAccessibilityValue(newName)
                    .labelsHidden()
                    .textFieldStyle(.roundedBorder)
                    .onSubmit(add)
                // action: prompt.laggaTillKameratyp, prompt.laggaTillObjektiv
                Button(L("common.add"), action: add)
                    .disabled(newName.wrappedValue.trimmingCharacters(in: .whitespaces).isEmpty)
                    .accessibilityLabel(addSpoken)
            }
            .controlSize(.small)
        }
    }
}

// MARK: Motion

private struct MotionSection: View {
    @Bindable var model: PromptBarModel

    var body: some View {
        let amount = PromptComposer.motionAmount(model.motionAmount)
        VStack(alignment: .leading, spacing: 8) {
            SectionTitle(title: L("promptOptions.motion"), systemImage: "wind")
            LabeledContent(L("promptOptions.motion.amount")) { Text(SpokenValue.percent(Double(amount) / 100)).monospacedDigit() }
            // action: prompt.rorelseVideo
            Slider(value: $model.motionAmount, in: 0...100, step: 5) {
                Text(L("promptOptions.motion.amount"))
            } minimumValueLabel: {
                Text(L("promptOptions.motion.still")).font(.caption).foregroundStyle(.secondary)
            } maximumValueLabel: {
                Text(L("promptOptions.motion.much")).font(.caption).foregroundStyle(.secondary)
            }
            .labelsHidden()
            .accessibilityValue(L("canvas.zoom.spoken", count: amount))
            .accessibilityIdentifier("promptOptions.motion")
            Text(L("promptOptions.motion.note"))
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            if amount != 50 {
                // action: prompt.aterstallRorelsenTill50
                Button(L("promptOptions.motion.reset", SpokenValue.percent(0.5))) { model.motionAmount = 50 }
                    .controlSize(.small)
            }
        }
    }
}
