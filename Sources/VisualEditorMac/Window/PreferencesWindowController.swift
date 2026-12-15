import AppKit
import ComponentLibrary
import EditorUI
import ImportExport
import SwiftUI
import UniformTypeIdentifiers
import ZIPFoundation

private func preferencesLocalizedFormat(_ key: String, _ value: CVarArg) -> String {
    String.localizedStringWithFormat(NSLocalizedString(key, comment: "Preferences interface"), value)
}

@MainActor
final class PreferencesWindowController: NSWindowController {
    init(onInsertComponent: @escaping (ComponentDefinition, String) -> Void) {
        let model = ComponentLibraryPreferencesModel(onInsertComponent: onInsertComponent)
        let view = PreferencesView(model: model)
        let hosting = NSHostingController(rootView: view)
        let window = NSWindow(contentViewController: hosting)
        window.title = NSLocalizedString("设置", comment: "Preferences window title")
        window.styleMask = [.titled, .closable, .miniaturizable, .resizable]
        window.setContentSize(NSSize(width: 760, height: 520))
        window.minSize = NSSize(width: 680, height: 460)
        window.center()
        super.init(window: window)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }
}

@MainActor
final class ComponentLibraryPreferencesModel: ObservableObject {
    @Published private(set) var records: [ComponentLibraryCatalogRecord] = []
    @Published var errorMessage: String?

    private var catalogURL: URL?
    @Published private(set) var componentErrors: [String: String] = [:]
    private var loadedComponents: [String: [ComponentDefinition]] = [:]
    let onInsertComponent: (ComponentDefinition, String) -> Void

    init(onInsertComponent: @escaping (ComponentDefinition, String) -> Void) {
        self.onInsertComponent = onInsertComponent
        do {
            let url = try ComponentLibraryCatalogStore.defaultURL()
            let catalog = try ComponentLibraryCatalogStore.load(from: url)
            catalogURL = url
            reload(catalog)
        } catch {
            errorMessage = String.localizedStringWithFormat(
                NSLocalizedString("无法读取组件库目录：%@", comment: "Library catalog read error"),
                error.localizedDescription
            )
        }
    }

    func addLibrary() {
        guard catalogURL != nil else {
            errorMessage = "组件库目录不可用，请关闭设置后重试。原有目录没有被替换。"
            return
        }
        let panel = NSOpenPanel()
        panel.title = NSLocalizedString("添加本地组件库", comment: "Add a local component library")
        panel.message = NSLocalizedString(
            "选择 Sketch 或 LarkDraw 组件库。添加后保留本地副本，源文件移动不会影响使用。",
            comment: "Component library file picker explanation"
        )
        panel.allowsMultipleSelection = false
        panel.canChooseFiles = true
        panel.canChooseDirectories = true
        panel.allowedContentTypes = [ImportExportFileType.sketch, .folder]
        panel.begin { [weak self] response in
            guard response == .OK, let url = panel.url else { return }
            let accessStarted = url.startAccessingSecurityScopedResource()
            defer {
                if accessStarted {
                    url.stopAccessingSecurityScopedResource()
                }
            }
            self?.importLibrary(at: url)
        }
    }

    func setEnabled(_ enabled: Bool, for record: ComponentLibraryCatalogRecord) {
        var catalog = ComponentLibraryCatalog(records: records)
        guard let index = catalog.records.firstIndex(where: { $0.id == record.id }) else { return }
        catalog.records[index].enabled = enabled
        persist(catalog)
    }

    func remove(_ record: ComponentLibraryCatalogRecord) {
        var catalog = ComponentLibraryCatalog(records: records)
        catalog.remove(id: record.id)
        persist(catalog)
    }

    func components(for record: ComponentLibraryCatalogRecord) -> [ComponentDefinition] {
        guard record.enabled else { return [] }
        return loadedComponents[record.id] ?? []
    }

    private func importLibrary(at url: URL) {
        guard let catalogURL else { return }
        do {
            let library: ComponentLibrary
            let thumbnailData: Data?
            if url.pathExtension.lowercased() == "sketch" {
                var imported = try ComponentLibraryImporter.importSketchLibrary(from: url)
                imported.name = url.deletingPathExtension().lastPathComponent
                library = imported
                thumbnailData = try sketchPreviewData(from: url)
            } else {
                library = try ComponentLibraryStore.load(from: url)
                let previewURL = url.appendingPathComponent("thumbnail.png")
                if FileManager.default.fileExists(atPath: previewURL.path) {
                    let size = try previewURL.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0
                    guard size <= 16 * 1024 * 1024 else { throw CocoaError(.fileReadTooLarge) }
                    let data = try Data(contentsOf: previewURL)
                    guard data.count <= 16 * 1024 * 1024 else { throw CocoaError(.fileReadTooLarge) }
                    thumbnailData = data
                } else {
                    thumbnailData = nil
                }
            }
            let catalog = try ComponentLibraryCatalogStore.install(library, thumbnailData: thumbnailData, catalogURL: catalogURL)
            reload(catalog)
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func sketchPreviewData(from sourceURL: URL) throws -> Data? {
        let archive = try Archive(url: sourceURL, accessMode: .read)
        guard let preview = archive["previews/preview.png"] else { return nil }
        let limit = 16 * 1024 * 1024
        guard preview.uncompressedSize <= UInt64(limit) else {
            throw CocoaError(.fileReadTooLarge)
        }
        var data = Data()
        _ = try archive.extract(preview) { chunk in
            guard chunk.count <= limit - data.count else { throw CocoaError(.fileReadTooLarge) }
            data.append(chunk)
        }
        return data
    }

    private func reload(_ catalog: ComponentLibraryCatalog) {
        var components: [String: [ComponentDefinition]] = [:]
        var errors: [String: String] = [:]
        for record in catalog.records where record.enabled {
            do {
                components[record.id] = try ComponentLibraryStore.load(from: record.packageURL).components
            } catch {
                errors[record.id] = String.localizedStringWithFormat(
                    NSLocalizedString("无法读取组件库，请重新添加：%@", comment: "Library load error"),
                    error.localizedDescription
                )
            }
        }
        loadedComponents = components
        componentErrors = errors
        records = catalog.records
    }

    private func persist(_ catalog: ComponentLibraryCatalog) {
        guard let catalogURL else { return }
        do {
            try ComponentLibraryCatalogStore.save(catalog, to: catalogURL)
            reload(catalog)
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}

private struct PreferencesView: View {
    @ObservedObject var model: ComponentLibraryPreferencesModel
    @State private var selectedTab = "general"

    private let tabs: [(String, String, String)] = [
        ("general", "通用", "settings"),
        ("canvas", "画布", "pencil-ruler"),
        ("layers", "图层", "layers"),
        ("components", "组件库", "library-square"),
        ("assets", "素材库", "image"),
        ("plugins", "插件", "puzzle"),
        ("presets", "预设", "sliders"),
        ("account", "账户", "user")
    ]

    var body: some View {
        VStack(spacing: 0) {
            tabBar
            Divider()
            if selectedTab == "general" {
                GeneralPreferencesView()
            } else if selectedTab == "components" {
                ComponentLibrarySettingsView(model: model)
            } else {
                Text("此设置页将在后续版本开放")
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .frame(minWidth: 680, minHeight: 460)
        .alert("组件库错误", isPresented: Binding(
            get: { model.errorMessage != nil },
            set: { if !$0 { model.errorMessage = nil } }
        )) {
            Button("好") { model.errorMessage = nil }
        } message: {
            Text(model.errorMessage ?? "")
        }
    }

    private var tabBar: some View {
        HStack(spacing: 18) {
            ForEach(tabs, id: \.0) { tab in
                Button {
                    selectedTab = tab.0
                } label: {
                    VStack(spacing: 6) {
                        preferencesIcon(tab.2, size: 25)
                        Text(LocalizedStringKey(tab.1))
                            .font(.system(size: 13))
                    }
                    .foregroundStyle(selectedTab == tab.0 ? Color.accentColor : Color.secondary)
                    .frame(width: 70, height: 72)
                    .background(selectedTab == tab.0 ? Color.accentColor.opacity(0.1) : .clear)
                    .clipShape(RoundedRectangle(cornerRadius: 12))
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 22)
        .padding(.vertical, 10)
    }

    @ViewBuilder
    private func preferencesIcon(_ name: String, size: CGFloat) -> some View {
        if let image = EditorUIResources.image(named: name) {
            Image(nsImage: image)
                .resizable()
                .aspectRatio(contentMode: .fit)
                .frame(width: size, height: size)
        } else {
            Image(systemName: "square.dashed")
                .font(.system(size: size))
        }
    }
}

private struct GeneralPreferencesView: View {
    @AppStorage("larkdraw.interfaceLanguage") private var interfaceLanguage = "zh-Hans"

    private var languageSelection: Binding<String> {
        Binding(
            get: { interfaceLanguage },
            set: { newValue in
                interfaceLanguage = newValue
                UserDefaults.standard.set([newValue], forKey: "AppleLanguages")
            }
        )
    }

    var body: some View {
        Form {
            Section("Language") {
                Picker("Language", selection: languageSelection) {
                    Text("English").tag("en")
                    Text("Chinese (Simplified)").tag("zh-Hans")
                }
                .pickerStyle(.menu)

                Text("Changes apply after you restart larkdraw.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
        .padding(20)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }
}

private struct ComponentLibrarySettingsView: View {
    @ObservedObject var model: ComponentLibraryPreferencesModel

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("库允许您在其他文档中使用组件。")
                .font(.title3.weight(.semibold))

            HStack {
                settingsIcon("filter", size: 17)
                    .foregroundStyle(.secondary)
                Text("筛选组件库")
                    .foregroundStyle(.secondary)
                Spacer()
                Button {
                    model.addLibrary()
                } label: {
                    Label("添加本地组件库…", systemImage: "plus")
                }
                .buttonStyle(.borderedProminent)
            }

            List {
                Section("本地") {
                    if model.records.isEmpty {
                        Text("尚未添加本地组件库")
                            .foregroundStyle(.secondary)
                    } else {
                        ForEach(model.records) { record in
                            libraryRow(record)
                        }
                    }
                }
            }
            .listStyle(.inset(alternatesRowBackgrounds: true))
        }
        .padding(24)
    }

    private func libraryRow(_ record: ComponentLibraryCatalogRecord) -> some View {
        VStack(alignment: .leading, spacing: 8) {
        HStack(spacing: 14) {
            Toggle("", isOn: Binding(
                get: { record.enabled },
                set: { model.setEnabled($0, for: record) }
            ))
            .toggleStyle(.checkbox)
            .labelsHidden()
            .accessibilityLabel(preferencesLocalizedFormat("启用组件库 %@", record.name))

            libraryThumbnail(record)

            VStack(alignment: .leading, spacing: 3) {
                Text(record.name).font(.headline)
                Text(verbatim: String.localizedStringWithFormat(
                    NSLocalizedString("%@ · %d 个组件", comment: "Component library summary"),
                    record.source.format.rawValue,
                    record.componentCount
                ))
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            Button(role: .destructive) {
                model.remove(record)
            } label: {
                Image(systemName: "trash")
            }
            .buttonStyle(.plain)
            .help("移除组件库")
            .accessibilityLabel(preferencesLocalizedFormat("移除组件库 %@", record.name))
        }
        if let error = model.componentErrors[record.id] {
            Text(error).font(.caption).foregroundStyle(.red).textSelection(.enabled)
        }
        if record.enabled {
            let components = model.components(for: record)
            if !components.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(components) { component in
                            Button {
                                model.onInsertComponent(component, record.name)
                            } label: {
                                VStack(spacing: 3) {
                                    settingsIcon("component", size: 17)
                                    Text(component.name.components(separatedBy: "/").last ?? component.name)
                                        .lineLimit(1)
                                }
                                .font(.caption)
                                .frame(width: 86, height: 48)
                                .background(Color.secondary.opacity(0.08))
                                .clipShape(RoundedRectangle(cornerRadius: 7))
                            }
                            .buttonStyle(.plain)
                            .help("插入组件")
                            .onDrag {
                                let payload = ComponentDragPayload(libraryName: record.name, component: component)
                                let value = (try? payload.encodedString()) ?? ""
                                return NSItemProvider(object: value as NSString)
                            }
                            .accessibilityLabel(preferencesLocalizedFormat("插入组件 %@", component.name))
                        }
                    }
                }
                .padding(.leading, 74)
            }
        }
        }
        .padding(.vertical, 5)
        .accessibilityElement(children: .contain)
        .accessibilityActions {
            ForEach(model.components(for: record)) { component in
                Button {
                    model.onInsertComponent(component, record.name)
                } label: {
                    Text(verbatim: preferencesLocalizedFormat("插入组件 %@", component.name))
                }
            }
            Button {
                model.remove(record)
            } label: {
                Text(verbatim: preferencesLocalizedFormat("移除组件库 %@", record.name))
            }
        }
    }

    @ViewBuilder
    private func libraryThumbnail(_ record: ComponentLibraryCatalogRecord) -> some View {
        if let path = record.thumbnailPath, let image = NSImage(contentsOfFile: path) {
            Image(nsImage: image)
                .resizable()
                .aspectRatio(contentMode: .fill)
                .frame(width: 64, height: 44)
                .clipped()
                .clipShape(RoundedRectangle(cornerRadius: 9))
        } else {
            Image(systemName: record.source.format == .sketch ? "scribble.variable" : "cube")
                .font(.system(size: 24))
                .frame(width: 44, height: 44)
                .background(Color.secondary.opacity(0.12))
                .clipShape(RoundedRectangle(cornerRadius: 9))
        }
    }

    @ViewBuilder
    private func settingsIcon(_ name: String, size: CGFloat) -> some View {
        if let image = EditorUIResources.image(named: name) {
            Image(nsImage: image)
                .resizable()
                .aspectRatio(contentMode: .fit)
                .frame(width: size, height: size)
        } else {
            Image(systemName: "square.dashed")
                .font(.system(size: size))
        }
    }
}
