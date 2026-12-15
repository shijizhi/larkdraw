import AppKit
import EditorCore
import SwiftUI

struct InspectorColorEditor: View {
    @Binding var color: ColorValue
    @Binding var opacity: Double
    var isEnabled: Bool = true
    var showsOpacity: Bool = true
    var showsHex: Bool = true
    /// Sketch stores compositing on the same color/effect style that owns the
    /// color. Keep the selector in the color popover so fill, border, shadow,
    /// and inner-shadow all expose the same source property.
    var blendMode: Binding<String>?
    var colorVariableID: ColorVariableID?
    var colorVariables: [ColorVariable] = []
    var onBindVariable: (ColorVariable) -> Void = { _ in }
    var onUnbindVariable: () -> Void = {}
    var onCreateVariable: (String, ColorValue) -> Void = { _, _ in }
    var onUpdateVariable: (ColorVariable) -> Void = { _ in }
    var onDeleteVariable: (ColorVariableID) -> Void = { _ in }

    @State private var isPickerPresented = false
    @State private var isNativePickerPresented = false
    // Retained for the legacy management view below; the visible picker uses
    // the Sketch-style segmented panel above.
    @State private var isVariablesPresented = false
    @State private var pickerTab = 0
    @State private var variableSearch = ""
    @State private var newVariableName = ""
    @State private var variableColorToEdit: ColorVariable?
    @State private var isVariableColorPickerPresented = false

    var body: some View {
        HStack(spacing: 8) {
            Button {
                isPickerPresented.toggle()
            } label: {
                Circle()
                    .fill(Color(nsColor: color.inspectorNSColor).opacity(opacity))
                    .overlay(
                        Circle()
                            .stroke(Color.black.opacity(0.08), lineWidth: 1)
                    )
                    .frame(width: 28, height: 28)
            }
            .buttonStyle(.plain)
            .popover(isPresented: $isPickerPresented, arrowEdge: .bottom) {
                colorPickerPopover
            }

            ColorPanelPresenter(color: $color, isPresented: $isNativePickerPresented)
                .frame(width: 0, height: 0)
                .opacity(0)

            if showsHex {
                InspectorHexField(
                    value: Binding(
                        get: { color.inspectorHexString },
                        set: { newValue in
                            if let parsed = ColorValue(hexString: newValue) {
                                color = parsed
                            }
                        }
                    ),
                    width: 118
                )
            }

            if showsOpacity {
                InspectorOpacityField(
                    value: Binding(
                        get: { opacity * 100 },
                        set: { newValue in
                            opacity = min(max(newValue, 0), 100) / 100
                        }
                    ),
                    width: 108
                )
            }
        }
        .disabled(!isEnabled)
    }

    private var colorPickerPopover: some View {
        VStack(spacing: 12) {
            Picker("", selection: $pickerTab) {
                Text(verbatim: localizedEditorString("自定义")).tag(0)
                Text(verbatim: localizedEditorString("变量")).tag(1)
            }
            .pickerStyle(.segmented)

            if pickerTab == 0 {
                customColorPanel
            } else {
                variablePanel
            }
        }
        .padding(14)
        .frame(width: 340)
    }

    private var customColorPanel: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 10) {
                Button { isNativePickerPresented = true } label: {
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill(Color(nsColor: color.inspectorNSColor).opacity(opacity))
                        .frame(width: 42, height: 42)
                        .overlay(RoundedRectangle(cornerRadius: 8).stroke(Color.black.opacity(0.12)))
                }
                .buttonStyle(.plain)
                InspectorHexField(
                    value: Binding(
                        get: { color.inspectorHexString },
                        set: { if let parsed = ColorValue(hexString: $0) { color = parsed } }
                    ),
                    width: 130
                )
                InspectorOpacityField(
                    value: Binding(
                        get: { opacity * 100 },
                        set: { opacity = min(max($0, 0), 100) / 100 }
                    ),
                    width: 92
                )
            }
            Text(verbatim: localizedEditorString("自定义颜色"))
                .font(.caption)
                .foregroundStyle(.secondary)

            if let blendMode {
                Menu {
                    Picker("", selection: blendMode) {
                        ForEach(sketchBlendModeOptions) { option in
                            Text(option.label).tag(option.value)
                        }
                    }
                    .pickerStyle(.inline)
                } label: {
                    HStack(spacing: 8) {
                        Image(systemName: "circle.lefthalf.filled")
                            .foregroundStyle(.secondary)
                        Text(sketchBlendModeOptions.first(where: { $0.value == blendMode.wrappedValue })?.label ?? blendMode.wrappedValue)
                        Spacer()
                        Image(systemName: "chevron.up.chevron.down")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 8)
                    .background(RoundedRectangle(cornerRadius: 10).fill(Color.gray.opacity(0.12)))
                }
                .buttonStyle(.plain)
            }
        }
    }

    private var variablePanel: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Image(systemName: "doc")
                    .foregroundStyle(.secondary)
                Text(verbatim: localizedEditorString("来自该文档"))
                    .font(.callout.weight(.medium))
                Spacer()
                Image(systemName: "chevron.up.chevron.down")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 8)
            .background(RoundedRectangle(cornerRadius: 10).fill(Color.gray.opacity(0.12)))

            HStack(spacing: 7) {
                Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                editorTextField("搜索", text: $variableSearch)
                    .textFieldStyle(.plain)
            }
            .padding(9)
            .overlay(RoundedRectangle(cornerRadius: 9).stroke(Color.accentColor, lineWidth: 1.5))

            let filtered = colorVariables.filter {
                variableSearch.isEmpty || $0.name.localizedCaseInsensitiveContains(variableSearch)
            }
            if filtered.isEmpty {
                Text(verbatim: localizedEditorString("没有颜色变量"))
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, minHeight: 60)
            } else {
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 8), spacing: 8) {
                    ForEach(filtered) { variable in
                        Button {
                            color = variable.color
                            onBindVariable(variable)
                            isPickerPresented = false
                        } label: {
                            RoundedRectangle(cornerRadius: 7, style: .continuous)
                                .fill(Color(nsColor: variable.color.inspectorNSColor))
                                .frame(height: 30)
                                .overlay(
                                    RoundedRectangle(cornerRadius: 7).stroke(
                                        variable.id == colorVariableID ? Color.accentColor : Color.black.opacity(0.12),
                                        lineWidth: variable.id == colorVariableID ? 2 : 1
                                    )
                                )
                        }
                        .buttonStyle(.plain)
                        .help(variable.name)
                    }
                }
            }

            HStack(spacing: 7) {
                editorTextField("新建变量", text: $newVariableName)
                    .textFieldStyle(.roundedBorder)
                Button {
                    let name = newVariableName.trimmingCharacters(in: .whitespacesAndNewlines)
                    guard !name.isEmpty else { return }
                    onCreateVariable(name, color)
                    newVariableName = ""
                } label: {
                    Image(systemName: "plus.circle.fill")
                        .font(.title3)
                }
                .buttonStyle(.plain)
            }
        }
    }

    private var variablePicker: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text(verbatim: localizedEditorString("颜色变量"))
                    .font(.headline)
                Spacer()
                Text(verbatim: localizedEditorString("来自该文档"))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            if let bound = colorVariables.first(where: { $0.id == colorVariableID }) {
                HStack(spacing: 8) {
                    Circle().fill(Color(nsColor: bound.color.inspectorNSColor)).frame(width: 16, height: 16)
                    Text(bound.name).lineLimit(1)
                    Spacer()
                    editorButton("转为自定义") {
                        color = bound.color
                        onUnbindVariable()
                    }
                    .buttonStyle(.borderless)
                }
                Divider()
            }
            ForEach(colorVariables) { variable in
                HStack(spacing: 8) {
                    Button {
                        variableColorToEdit = variable
                        isVariableColorPickerPresented = true
                    } label: {
                        Circle().fill(Color(nsColor: variable.color.inspectorNSColor)).frame(width: 18, height: 18)
                    }
                    .buttonStyle(.plain)
                    editorTextField("变量名称", text: Binding(
                        get: { variable.name },
                        set: { name in
                            var updated = variable
                            updated.name = name
                            onUpdateVariable(updated)
                        }
                    ))
                    .textFieldStyle(.plain)
                    Spacer()
                    Button {
                        color = variable.color
                        onBindVariable(variable)
                        isVariablesPresented = false
                    } label: {
                        Image(systemName: variable.id == colorVariableID ? "checkmark.circle.fill" : "link")
                            .foregroundStyle(variable.id == colorVariableID ? Color.accentColor : .secondary)
                    }
                    .buttonStyle(.borderless)
                    .help(Text(verbatim: localizedEditorString("使用此变量")))
                    Button(role: .destructive) { onDeleteVariable(variable.id) } label: {
                        Image(systemName: "trash").font(.system(size: 11))
                    }
                    .buttonStyle(.borderless)
                }
                .padding(.vertical, 3)
            }
            Divider()
            HStack(spacing: 6) {
                editorTextField("新变量名称", text: $newVariableName)
                    .textFieldStyle(.roundedBorder)
                editorButton("创建") {
                    let name = newVariableName.trimmingCharacters(in: .whitespacesAndNewlines)
                    guard !name.isEmpty else { return }
                    onCreateVariable(name, color)
                    newVariableName = ""
                }
                .buttonStyle(.borderedProminent)
            }
        }
        .padding(14)
        .frame(width: 260)
    }
}

private struct ColorPanelPresenter: NSViewRepresentable {
    @Binding var color: ColorValue
    @Binding var isPresented: Bool

    func makeCoordinator() -> Coordinator {
        Coordinator(color: $color, isPresented: $isPresented)
    }

    func makeNSView(context: Context) -> NSColorWell {
        let well = NSColorWell()
        well.isBordered = false
        well.isHidden = true
        well.target = context.coordinator
        well.action = #selector(Coordinator.colorChanged(_:))
        context.coordinator.colorWell = well
        return well
    }

    func updateNSView(_ nsView: NSColorWell, context: Context) {
        let nsColor = color.inspectorNSColor
        if nsView.color != nsColor {
            nsView.color = nsColor
        }

        if isPresented {
            isPresented = false
            nsView.activate(true)
        }
    }

    final class Coordinator: NSObject {
        @Binding var color: ColorValue
        @Binding var isPresented: Bool
        weak var colorWell: NSColorWell?

        init(color: Binding<ColorValue>, isPresented: Binding<Bool>) {
            _color = color
            _isPresented = isPresented
        }

        @MainActor @objc func colorChanged(_ sender: NSColorWell) {
            color = ColorValue(nsColor: sender.color)
            isPresented = false
            NSColorPanel.shared.orderOut(nil)
        }
    }
}

private struct InspectorHexField: View {
    @Binding var value: String
    let width: CGFloat?

    @State private var draft: String = ""
    @FocusState private var isFocused: Bool

    var body: some View {
        HStack(spacing: 6) {
            Text("#")
                .font(.callout.weight(.medium))
                .foregroundStyle(.secondary)

            TextField("", text: $draft)
                .textFieldStyle(.plain)
                .font(.system(.callout, design: .monospaced))
                .multilineTextAlignment(.leading)
                .focused($isFocused)
                .onAppear(perform: syncDraftFromValue)
                .onChange(of: value) { _ in
                    if !isFocused {
                        syncDraftFromValue()
                    }
                }
                .onChange(of: isFocused) { focused in
                    if !focused {
                        commitDraft()
                    }
                }
                .onSubmit(commitDraft)

            Spacer(minLength: 0)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .frame(width: width, alignment: .leading)
        .background(pillBackground)
    }

    private var pillBackground: some View {
        RoundedRectangle(cornerRadius: 12, style: .continuous)
            .fill(Color.gray.opacity(0.12))
            .overlay(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .stroke(Color.black.opacity(0.025), lineWidth: 1)
            )
    }

    private func syncDraftFromValue() {
        draft = value.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private func commitDraft() {
        guard let parsed = ColorValue(hexString: draft) else {
            syncDraftFromValue()
            return
        }
        value = parsed.inspectorHexString
    }
}

private struct InspectorOpacityField: View {
    @Binding var value: Double
    let width: CGFloat

    @State private var draft: String = ""
    @FocusState private var isFocused: Bool

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: "checkerboard.rectangle")
                .font(.system(size: 13, weight: .regular))
                .foregroundStyle(.secondary)

            TextField("", text: $draft)
                .textFieldStyle(.plain)
                .font(.system(.callout, design: .monospaced))
                .multilineTextAlignment(.trailing)
                .focused($isFocused)
                .onAppear(perform: syncDraftFromValue)
                .onChange(of: value) { _ in
                    if !isFocused {
                        syncDraftFromValue()
                    }
                }
                .onChange(of: isFocused) { focused in
                    if !focused {
                        commitDraft()
                    }
                }
                .onSubmit(commitDraft)

            Text("%")
                .font(.callout.weight(.medium))
                .foregroundStyle(.secondary)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .frame(width: width, alignment: .leading)
        .background(pillBackground)
    }

    private var pillBackground: some View {
        RoundedRectangle(cornerRadius: 12, style: .continuous)
            .fill(Color.gray.opacity(0.12))
            .overlay(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .stroke(Color.black.opacity(0.025), lineWidth: 1)
            )
    }

    private func syncDraftFromValue() {
        draft = String(Int(value.rounded()))
    }

    private func commitDraft() {
        guard let parsed = Double(draft.trimmingCharacters(in: .whitespacesAndNewlines)) else {
            syncDraftFromValue()
            return
        }
        value = min(max(parsed, 0), 100)
    }
}

extension ColorValue {
    init(nsColor: NSColor) {
        let rgb = nsColor.usingColorSpace(.deviceRGB) ?? nsColor
        let r = Int((rgb.redComponent * 255).rounded())
        let g = Int((rgb.greenComponent * 255).rounded())
        let b = Int((rgb.blueComponent * 255).rounded())
        self = .hex(String(format: "#%02X%02X%02X", r, g, b))
    }

    var inspectorNSColor: NSColor {
        switch self {
        case .rgba(let r, let g, let b, _):
            return NSColor(calibratedRed: r, green: g, blue: b, alpha: 1)
        case .hex(let hex):
            return NSColor(hexString: hex, alpha: 1)
        }
    }

    var inspectorHexString: String {
        // Do not round-trip through NSColor here. Sketch stores these channel
        // values directly, while converting calibrated RGB to deviceRGB
        // applies a profile transform and changes e.g. 0.11027 (#1C) to
        // 0.14688 (#25) on this Mac.
        switch self {
        case .rgba(let red, let green, let blue, _):
            let r = Int((min(max(red, 0), 1) * 255).rounded())
            let g = Int((min(max(green, 0), 1) * 255).rounded())
            let b = Int((min(max(blue, 0), 1) * 255).rounded())
            return String(format: "#%02X%02X%02X", r, g, b)
        case .hex(let hex):
            let normalized = hex.trimmingCharacters(in: .whitespacesAndNewlines)
                .trimmingCharacters(in: CharacterSet(charactersIn: "#"))
            return "#" + normalized.uppercased()
        }
    }

    init?(hexString: String) {
        let trimmed = hexString.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        let normalized = trimmed.hasPrefix("#") ? String(trimmed.dropFirst()) : trimmed
        guard normalized.count == 6, normalized.allSatisfy({ $0.isHexDigit }) else {
            return nil
        }
        self = .hex("#\(normalized.uppercased())")
    }
}

private extension NSColor {
    convenience init(hexString: String, alpha: CGFloat) {
        let sanitized = hexString.trimmingCharacters(in: CharacterSet.alphanumerics.inverted)
        var value: UInt64 = 0
        Scanner(string: sanitized).scanHexInt64(&value)
        let r, g, b: CGFloat
        switch sanitized.count {
        case 6:
            r = CGFloat((value & 0xFF0000) >> 16) / 255
            g = CGFloat((value & 0x00FF00) >> 8) / 255
            b = CGFloat(value & 0x0000FF) / 255
        default:
            r = 0.85
            g = 0.91
            b = 1.0
        }
        self.init(calibratedRed: r, green: g, blue: b, alpha: alpha)
    }
}
