# macOS 原生轻量设计工具技术架构设计

## 1. 架构目标

产品定位：

> 面向开发者、独立开发者和小团队的 macOS 原生视觉设计工具，以流畅、可靠的矢量编辑为基础，覆盖 Logo、App Icon、UI 页面、宣传图和开发资源导出，后续逐步增加 AI 辅助设计能力。

商业目标：

- 单人团队长期维护；
- 年收入目标 50 万美元；
- 以本地编辑器为核心；
- 不依赖云端才能工作；
- 不建设实时多人协作；
- 优先保证可靠性、流畅度和产品质感；
- AI 是编辑器上层能力，不侵入核心数据结构；
- 未来可支持插件、自动化和更多开发者工作流，但第一阶段不实现完整插件系统。

## 2. 总体技术选择

### 2.1 开发语言

核心语言统一使用：

- Swift 6；
- Metal Shading Language；
- 少量 C/C++ 仅用于必须集成的第三方库。

第一阶段不引入 Rust。

Rust 在计算密集型模块、跨平台核心或复杂 SVG 处理方面有潜在价值，但现阶段会增加：

- Swift/Rust FFI；
- 内存生命周期管理；
- 构建链；
- 崩溃排查；
- App Store 打包；
- 调试复杂度。

对于单人 macOS 产品，优先保持整个核心系统都可以直接在 Xcode 内调试。

后期仅在以下条件同时出现时考虑 Rust：

1. 某个算法已经成为明确性能瓶颈；
2. Swift 实现无法达到目标；
3. 该模块边界清晰；
4. 模块不频繁调用 AppKit、Metal 或 Core Text；
5. 未来确实存在跨平台需求。

### 2.2 UI 技术

采用混合架构：

- AppKit：应用窗口、菜单、键盘事件、鼠标事件、拖放、剪贴板、文本输入和文档生命周期；
- SwiftUI：检查器面板、设置页面、欢迎页面、导出面板、模板浏览器等普通界面；
- Metal：主画布渲染；
- Core Text：文字排版；
- Core Graphics：路径、PDF、部分离屏渲染和格式交换；
- ImageIO：位图导入导出；
- Uniform Type Identifiers：文件类型声明。

AppKit 负责整个应用的“骨架”，SwiftUI 负责普通业务界面，而不是反过来。

设计编辑器高度依赖：

- 精确鼠标事件；
- responder chain；
- 键盘焦点；
- 菜单命令；
- 拖放；
- 多窗口；
- 文档管理；
- 文本输入法；
- NSUndoManager；
- 光标切换。

建议的界面层次：

```text
NSApplication
└── DocumentWindowController
    ├── Toolbar
    ├── LeftSidebarHost
    │   └── SwiftUI
    ├── CanvasContainerView
    │   └── MTKView / CAMetalLayer
    ├── InspectorHost
    │   └── SwiftUI
    └── StatusBarHost
        └── SwiftUI / AppKit
```

### 2.3 Metal 画布

初始阶段使用 `MTKView`。

`MTKView` 已经封装 Metal drawable、render pass、深度/模板纹理及 `CAMetalLayer` 管理，适合快速建立稳定的渲染主循环。

后期只有在以下需求出现后才考虑改成自定义 `NSView + CAMetalLayer`：

- 需要更精确控制帧提交；
- 多画布共享渲染资源；
- 需要自定义 drawable 调度；
- MTKView 成为可量化的性能瓶颈；
- 需要复杂的后台渲染策略。

## 3. 总体分层

```text
┌─────────────────────────────────────────────┐
│               Application Layer             │
│ 窗口、菜单、文档打开、授权、更新、偏好设置      │
├─────────────────────────────────────────────┤
│                  UI Layer                   │
│ 工具栏、图层面板、属性面板、导出、模板、欢迎页   │
├─────────────────────────────────────────────┤
│              Interaction Layer              │
│ 工具、鼠标、键盘、选择、吸附、手柄、文本编辑     │
├─────────────────────────────────────────────┤
│                Command Layer                │
│ 编辑命令、事务、撤销重做、批量操作、AI 命令      │
├─────────────────────────────────────────────┤
│               Document Domain               │
│ 页面、画板、图层、路径、文字、样式、资源、组件    │
├─────────────────────────────────────────────┤
│               Rendering Layer               │
│ Scene、脏区域、几何缓存、Metal 渲染、拾取         │
├─────────────────────────────────────────────┤
│                Services Layer               │
│ 导入导出、字体、缩略图、自动保存、诊断、授权      │
├─────────────────────────────────────────────┤
│               Persistence Layer             │
│ 文档包、序列化、迁移、恢复、资源存储              │
└─────────────────────────────────────────────┘
```

最重要的依赖规则：

```text
UI → Interaction → Command → Document
                       ↓
                 Rendering / Services
```

禁止：

```text
Renderer 直接修改 Document
SwiftUI View 直接修改图层属性
AI 模块直接修改内存模型
导入导出模块依赖窗口或面板
```

所有设计内容修改必须经过 Command Layer。

## 4. 工程目录结构

初期采用单一 Xcode Workspace，内部拆分 Swift Package。

```text
VisualEditor/
├── VisualEditor.xcworkspace
├── Apps/
│   └── VisualEditorMac/
│       ├── App/
│       ├── Window/
│       ├── Menus/
│       ├── Commands/
│       ├── Entitlements/
│       └── Resources/
│
├── Packages/
│   ├── EditorCore/
│   │   ├── Document/
│   │   ├── Scene/
│   │   ├── Geometry/
│   │   ├── Style/
│   │   ├── Text/
│   │   └── Components/
│   │
│   ├── EditorCommands/
│   │   ├── Commands/
│   │   ├── Transactions/
│   │   ├── Undo/
│   │   └── Validation/
│   │
│   ├── EditorInteraction/
│   │   ├── Tools/
│   │   ├── Selection/
│   │   ├── Handles/
│   │   ├── Snapping/
│   │   ├── Gestures/
│   │   └── HitTesting/
│   │
│   ├── MetalCanvas/
│   │   ├── Renderer/
│   │   ├── RenderGraph/
│   │   ├── GeometryCache/
│   │   ├── Textures/
│   │   ├── Shaders/
│   │   ├── Picking/
│   │   └── Debug/
│   │
│   ├── DocumentIO/
│   │   ├── NativeFormat/
│   │   ├── Migration/
│   │   ├── Recovery/
│   │   └── Autosave/
│   │
│   ├── ImportExport/
│   │   ├── SVG/
│   │   ├── PDF/
│   │   ├── Bitmap/
│   │   ├── AppIcon/
│   │   └── ExportPipeline/
│   │
│   ├── EditorUI/
│   │   ├── Inspector/
│   │   ├── LayerPanel/
│   │   ├── Toolbar/
│   │   ├── ExportPanel/
│   │   └── Components/
│   │
│   ├── AIKit/
│   │   ├── Schema/
│   │   ├── Planning/
│   │   ├── Providers/
│   │   └── Validation/
│   │
│   └── Shared/
│       ├── Logging/
│       ├── Diagnostics/
│       ├── Preferences/
│       └── Utilities/
│
├── Tests/
│   ├── CoreTests/
│   ├── CommandTests/
│   ├── RenderingTests/
│   ├── ImportExportTests/
│   └── DocumentCompatibilityTests/
│
└── Fixtures/
    ├── Documents/
    ├── SVG/
    ├── PDF/
    └── ExpectedRenders/
```

拆分目的：

1. 限制依赖方向；
2. 使核心逻辑可以脱离 UI 测试；
3. 避免后期所有代码都集中在 App Target。

## 5. 文档领域模型

### 5.1 核心对象

```text
DesignDocument
├── metadata
├── pages[]
├── assets
├── sharedStyles
├── components
└── documentSettings

DesignPage
├── id
├── name
├── rootLayers[]
└── pageSettings

DesignNode
├── id
├── name
├── parentID
├── children[]
├── transform
├── bounds
├── visibility
├── locked
├── opacity
├── blendMode
├── fills[]
├── strokes[]
├── effects[]
└── nodePayload
```

`nodePayload` 使用明确枚举：

```swift
enum NodePayload {
    case rectangle(RectangleData)
    case ellipse(EllipseData)
    case path(PathData)
    case text(TextData)
    case image(ImageData)
    case group(GroupData)
    case artboard(ArtboardData)
    case component(ComponentData)
    case componentInstance(ComponentInstanceData)
}
```

避免使用：

- 任意字典；
- JSON 直接驱动运行时；
- 为每种图层建立庞大继承体系；
- 把渲染状态存入文档模型。

### 5.2 ID 和引用

所有长期存在对象使用稳定 ID：

```swift
struct NodeID: Hashable, Codable, Sendable {
    let rawValue: UUID
}
```

组件实例、样式、资源引用全部通过 ID，而不是直接持有对象引用。

运行时建立：

```text
NodeID → Node
StyleID → SharedStyle
AssetID → Asset
```

### 5.3 坐标系统

文档坐标统一使用 `Double`。

建议：

```text
文档空间：左上角原点，Y 向下
视图空间：左上角原点，Y 向下
Metal 空间：渲染阶段转换
```

核心变换：

```text
local → parent → document → viewport → clip
```

每个节点只保存本地变换：

```swift
struct Transform2D: Codable, Sendable {
    var translation: SIMD2<Double>
    var rotation: Double
    var scale: SIMD2<Double>
    var skew: SIMD2<Double>
}
```

## 6. Command 架构

Command System 是整个编辑器最重要的架构中心。

### 6.1 所有编辑通过命令发生

```swift
protocol EditorCommand: Sendable {
    func apply(to document: inout DesignDocument) throws
    func inverted(using document: DesignDocument) throws -> EditorCommand
}
```

典型命令：

```text
CreateNodeCommand
DeleteNodesCommand
MoveNodesCommand
ResizeNodesCommand
RotateNodesCommand
SetFillCommand
SetStrokeCommand
SetTextCommand
ReorderNodesCommand
GroupNodesCommand
UngroupNodesCommand
BooleanOperationCommand
ConvertTextToPathCommand
```

UI 不直接修改节点属性，而是发送命令。

### 6.2 命令事务

```text
beginTransaction("Move Layers")
├── preview MoveNodes
├── preview MoveNodes
├── preview MoveNodes
└── commit final MoveNodes
```

事务包含：

- 原始值；
- 预览值；
- 最终提交值；
- 受影响节点 ID；
- 脏区域；
- Undo 描述。

### 6.3 Undo/Redo

```text
CommandDispatcher
├── execute(command)
├── beginTransaction()
├── updateTransaction()
├── commitTransaction()
├── cancelTransaction()
├── undo()
└── redo()
```

### 6.4 AI 复用命令体系

```text
用户自然语言
  ↓
AI Planner
  ↓
结构化命令草案
  ↓
Schema Validation
  ↓
Document Validation
  ↓
Preview
  ↓
CommandDispatcher
  ↓
Undoable Transaction
```

AI 不直接修改文档。

## 7. Interaction 架构

### 7.1 Tool 状态机

```swift
protocol EditorTool {
    mutating func mouseDown(_ event: CanvasEvent, context: ToolContext)
    mutating func mouseDragged(_ event: CanvasEvent, context: ToolContext)
    mutating func mouseUp(_ event: CanvasEvent, context: ToolContext)
    mutating func keyDown(_ event: KeyEvent, context: ToolContext)
    mutating func cancel(context: ToolContext)
}
```

工具包括：

```text
SelectionTool
RectangleTool
EllipseTool
PenTool
TextTool
ArtboardTool
HandTool
ZoomTool
EyedropperTool
```

### 7.2 Selection Model

选择状态属于编辑会话，不属于文档：

```swift
struct SelectionState {
    var selectedNodeIDs: OrderedSet<NodeID>
    var primaryNodeID: NodeID?
    var editingNodeID: NodeID?
    var selectedPathPoints: Set<PathPointID>
}
```

### 7.3 Hit Testing

分成两级：

1. CPU 粗筛：R-tree、四叉树或动态 AABB Tree；
2. 精确测试：路径内部、描边距离、文字 glyph 范围、局部坐标。

第一阶段不建议完全依赖 GPU color picking。

### 7.4 Snapping

```swift
protocol SnapProvider {
    func candidates(
        for movingBounds: Rect,
        in context: SnapContext
    ) -> [SnapCandidate]
}
```

候选来源：

- 画板边缘；
- 节点边缘；
- 节点中心；
- 等间距；
- 网格；
- 辅助线；
- 像素边界。

## 8. 渲染架构

### 8.1 文档树和渲染树分离

```text
DesignDocument
  ↓ SceneBuilder
RenderScene
  ├── RenderNode
  ├── GeometryHandle
  ├── MaterialHandle
  ├── TextureHandle
  └── DrawOrder
```

### 8.2 增量更新

```swift
struct DocumentChangeSet {
    var insertedNodeIDs: Set<NodeID>
    var removedNodeIDs: Set<NodeID>
    var geometryChanged: Set<NodeID>
    var styleChanged: Set<NodeID>
    var transformChanged: Set<NodeID>
    var hierarchyChanged: Set<NodeID>
    var textChanged: Set<NodeID>
}
```

Renderer 根据 ChangeSet 做局部更新。

### 8.3 渲染管线

```text
1. Background Pass
2. Artboard Shadow Pass
3. Main Shape Pass
4. Image Pass
5. Text Pass
6. Effect Pass
7. Selection Overlay Pass
8. Guides and Handles Pass
9. Debug Overlay Pass
```

### 8.4 几何渲染

基础参数图形可使用参数化 shader 或实例化几何。

任意路径：

```text
Path
  ↓ Flatten / Tessellate
Triangles
  ↓ GPU Buffer
Metal Draw
```

路径三角化独立为 `PathTessellator`。

### 8.5 文字渲染

文字排版使用 Core Text：

```text
TextModel
  ↓
TextLayoutEngine
  ↓
GlyphRun
  ↓
TextRenderer
```

Metal 只负责渲染已布局 glyph。

### 8.6 渲染调度

编辑器采用事件驱动重绘：

- 文档变化；
- 鼠标拖动；
- 缩放和平移；
- 光标闪烁；
- 动画；
- 图像异步加载完成。

空闲时停止连续绘制。

## 9. 并发模型

### 9.1 主线程

负责：

- AppKit 和 SwiftUI；
- 输入事件；
- 编辑会话状态；
- Command 提交；
- 文档可观察状态；
- Metal draw 调度。

### 9.2 后台任务

负责：

- 文件序列化；
- 自动保存；
- SVG/PDF 解析；
- 大图解码；
- 缩略图生成；
- 路径三角化；
- 导出；
- AI 请求；
- 文件诊断。

### 9.3 Actor 设计

```text
@MainActor
EditorSession
DocumentController
CommandDispatcher
SelectionController

actor
AutosaveService
ExportService
ThumbnailService
AIService
```

后台任务只接收不可变快照。

## 10. 文件格式

### 10.1 使用文档包

```text
MyDesign.vdesign/
├── document.json
├── manifest.json
├── assets/
├── previews/
└── recovery/
```

### 10.2 Manifest

```json
{
  "format": "com.example.visualdocument",
  "version": 3,
  "minimumReaderVersion": 2,
  "documentID": "...",
  "createdAt": "...",
  "modifiedAt": "...",
  "generator": {
    "app": "VisualEditor",
    "version": "1.4.0"
  }
}
```

### 10.3 文件版本迁移

```text
File V1
  ↓ Migration 1→2
Document V2
  ↓ Migration 2→3
Current Document V3
```

### 10.4 保存策略

```text
1. 获取不可变文档快照
2. 写入临时 package
3. 验证必要文件
4. fsync
5. 原子替换正式文件
6. 更新保存版本号
```

### 10.5 自动保存与恢复

每次命令提交后异步追加轻量 journal，应用异常退出后重放 journal 恢复。

## 11. SVG、PDF 和位图导入导出

### 11.1 统一中间表示

```text
SVG / PDF / Bitmap
        ↓
ImportedScene
        ↓ Normalize
DesignNode Tree
```

导出统一使用：

```text
ExportRequest
├── documentSnapshot
├── nodeIDs / artboardIDs
├── format
├── scale
├── background
├── colorProfile
└── namingRule
```

### 11.2 SVG 支持边界

首版支持：

- path；
- rect；
- circle；
- ellipse；
- line；
- polygon；
- polyline；
- group；
- transform；
- fill；
- stroke；
- linear/radial gradient；
- 有限 text；
- image。

首版延后：

- filters；
- 完整 masks；
- animation；
- script；
- foreignObject；
- 复杂 CSS；
- 外部网络资源。

### 11.3 PDF

首版重点支持 PDF 导出。

PDF 导入先作为不可编辑 PDF 图层，后续再考虑路径级解析。

## 12. UI 状态管理

```text
ApplicationState
├── LicenseState
├── PreferencesState
└── RecentDocumentsState
```

其中 `RecentDocumentsState` 只负责最近打开列表和欢迎页，不负责 crash recovery。

应用启动时的窗口策略如下：

```text
1. 有未正常退出的恢复会话 → 恢复对应文档窗口
2. 没有恢复会话 → 打开 Recent / Welcome 窗口
3. 从 Recent 打开文档 → 记录到最近列表
4. 关闭已打开文档窗口 → 清除对应恢复记录
```

本地 `RecentDocumentsState` 优先作为 MRU 缓存；如果本地缓存为空，会从系统 `NSDocumentController` 的 recent documents 做 bootstrap。

```text
DocumentSession
├── DocumentController
├── SelectionController
├── ViewportController
├── ToolController
├── InspectorController
├── CommandDispatcher
└── RenderCoordinator
```

SwiftUI 面板读取投影后的 View Model，属性修改仍发送 Command。

## 13. AI 扩展架构

### 13.1 AI 可读取的数据

通过 `DesignContextBuilder` 生成有限结构化上下文，而不是发送整个原始文档。

### 13.2 Provider 抽象

```swift
protocol AIProvider {
    func complete(
        request: AIRequest
    ) async throws -> AIResponse
}
```

可实现：

```text
OpenAIProvider
AnthropicProvider
GeminiProvider
OpenAICompatibleProvider
LocalModelProvider
```

首版优先 BYOK，API Key 存入 Keychain。

### 13.3 AI 命令权限

```text
Level 1：只读分析
Level 2：修改当前选择
Level 3：在当前页面创建内容
Level 4：跨页面批量修改
```

默认只允许 Level 1 和 Level 2。

## 14. 开发者专项功能架构

### 14.1 App Icon

建立通用 Recipe 系统：

```swift
struct ExportRecipe {
    var name: String
    var outputs: [ExportOutput]
    var namingRule: NamingRule
    var postProcessors: [PostProcessor]
}
```

App Icon 作为内置 Recipe：

```text
源画板
  ↓
多尺寸渲染
  ↓
PNG 输出
  ↓
生成 Contents.json
  ↓
打包 .appiconset
```

### 14.2 Design Tokens

支持：

```text
ColorToken
TypographyToken
SpacingToken
RadiusToken
```

```swift
enum StyleValue<T> {
    case literal(T)
    case token(TokenID)
}
```

后续可导出 JSON、CSS variables、Swift 和 Tailwind config。

## 15. 性能目标

### 15.1 交互性能

内部目标：

- 普通拖动保持屏幕刷新率；
- 1000 个普通图层下缩放和平移无明显卡顿；
- 5000 个简单图层仍可编辑；
- 常规文档打开时间低于 1 秒；
- 自动保存不阻塞主线程；
- 导出不冻结 UI。

### 15.2 缓存层级

```text
Document Cache
├── world transform
├── world bounds
├── style resolution
└── spatial index

Geometry Cache
├── tessellated fills
├── tessellated strokes
└── text glyph runs

GPU Cache
├── vertex/index buffers
├── textures
├── glyph atlas
└── pipeline states

Preview Cache
├── page thumbnails
├── component thumbnails
└── export previews
```

## 16. 测试架构

### 16.1 Core 单元测试

覆盖：

- 几何变换；
- bounds；
- 图层树操作；
- Command；
- Undo/Redo；
- group/ungroup；
- 文档迁移；
- token 引用；
- 组件实例。

### 16.2 Golden Render Tests

固定文档渲染为图片，与基准图比较，检测 shader、路径、文字、混合模式和导出回归。

### 16.3 Round-trip Tests

```text
Document
  ↓ Save
File
  ↓ Load
Document
  ↓ semantic compare
```

SVG 同样执行导入、导出、重导入测试。

### 16.4 Fuzz Tests

重点测试：

- SVG；
- 文档 JSON；
- 路径数据；
- 颜色；
- 极端矩阵；
- 超大坐标；
- 损坏图片。

### 16.5 性能基准

```text
1k rectangles
5k rectangles
1k paths
complex SVG
large bitmap
long text document
100-step undo
bulk export
```

## 17. 日志和诊断

统一结构化日志分类：

```text
app
document
render
interaction
import
export
autosave
ai
license
```

诊断包：

```text
diagnostics.zip
├── app-info.json
├── system-info.json
├── logs/
├── crash-reports/
├── document-summary.json
└── render-capabilities.json
```

默认不记录用户文档具体文字和图片内容。

## 18. 授权与分发

建议双渠道：

```text
官网版
├── Developer ID 签名
├── Apple Notarization
├── 自有授权
└── 应用内更新

Mac App Store 版
├── Sandbox
├── StoreKit
└── App Store 更新
```

通过抽象统一授权：

```swift
protocol LicenseProvider {
    func currentEntitlement() async -> Entitlement
    func purchase() async throws
    func restore() async throws
}
```

第一阶段可优先发布官网版。

## 19. 不应加入的基础设施

单人团队初期不建议引入：

- PostgreSQL；
- Redis；
- Kubernetes；
- Electron；
- Web 前端；
- 微服务；
- 自建账号系统；
- 云文档；
- 实时同步；
- CRDT；
- 消息队列；
- 遥测数据仓库；
- 复杂插件沙箱；
- 自建 AI Gateway。

## 20. 推荐实施顺序

### 阶段 A：编辑器骨架

产出：

- AppKit 主窗口；
- SwiftUI 左右面板；
- MTKView 画布；
- 文档坐标和视口；
- 平移、缩放；
- 空文档保存和打开；
- CommandDispatcher；
- Undo/Redo。

验证：可以稳定创建、保存、关闭和重新打开文档。

### 阶段 B：基础图形闭环

产出：

- 矩形；
- 椭圆；
- 填充；
- 描边；
- 选择；
- 移动；
- 缩放；
- 图层面板；
- PNG 导出。

验证：用户可以完成一张简单海报并导出图片。

### 阶段 C：可靠矢量编辑

产出：

- Path 模型；
- Pen Tool；
- 节点编辑；
- 贝塞尔手柄；
- 布尔运算；
- SVG 导入导出；
- 几何缓存；
- Golden Render Tests。

验证：用户可以制作并导出简单 Logo。

### 阶段 D：文字与 UI 设计

产出：

- Core Text 排版；
- 文本编辑；
- 字体选择；
- 智能吸附；
- 对齐分布；
- 多画板；
- 基础自动布局；
- PDF 导出。

验证：用户可以完成一张高保真 App 页面。

### 阶段 E：商业发布基础

产出：

- 自动保存；
- 崩溃恢复；
- 文件迁移；
- 缩略图；
- 导出面板；
- 授权；
- 试用；
- 更新；
- 诊断包；
- 性能测试。

验证：产品可交给陌生用户长期使用。

### 阶段 F：开发者差异化

产出：

- App Icon Recipe；
- `.appiconset`；
- 批量导出；
- SVG 优化；
- Design Tokens；
- App Store 截图模板。

验证：独立开发者可以完成产品发布所需的主要视觉资源。

### 阶段 G：AI 辅助

产出：

- AI Provider；
- BYOK；
- DesignContext；
- AI Command Schema；
- 预览和确认；
- 自然语言修改选择对象；
- 布局和样式检查。

验证：AI 修改全部是结构化、可预览、可撤销的编辑命令。

## 21. 最终架构原则

1. 文档模型是唯一真实来源。
2. 渲染状态不写入文档。
3. 所有编辑都经过 Command。
4. 所有后台任务只处理不可变快照。
5. AI 只能生成受控命令，不能直接修改文件。
6. AppKit 负责专业 macOS 交互，SwiftUI 负责普通面板。
7. Metal 只负责画布，不负责业务逻辑。
8. 导入格式不能定义内部模型。
9. 文件兼容和恢复能力优先于高级功能。
10. 每个复杂能力都先形成独立、可测试的最小闭环。
11. 不因未来可能跨平台而提前牺牲 macOS 原生体验。
12. 不为理论上的百万用户建设当前不需要的基础设施。

这套架构的核心，是把最难变化的部分——文档模型、Command、渲染边界和文件格式——提前设计稳定。普通面板、工具、开发者专项能力和 AI 功能可以在此基础上持续增加，而不需要重写整个应用。
