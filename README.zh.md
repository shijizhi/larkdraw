<div align="center">
  <img src="Packaging/MacApp/Brand/larkdraw-app-icon.png" width="128" alt="LarkDraw 应用图标" />
  <h1>LarkDraw</h1>
  <p><strong>一款通过人机协作复刻 Sketch 核心流程的独立 Mac 矢量编辑器。</strong><br />
  为矢量创意而生的原生工作空间。</p>
  <p>
    <img src="https://img.shields.io/badge/platform-Apple%20Silicon-111827?style=flat-square" alt="Apple Silicon" />
    <img src="https://img.shields.io/badge/macOS-13%2B-2563eb?style=flat-square" alt="macOS 13 或更新版本" />
    <img src="https://img.shields.io/badge/license-MIT-10b981?style=flat-square" alt="MIT 许可证" />
    <img src="https://img.shields.io/badge/distribution-source%20only-f59e0b?style=flat-square" alt="仅发布源代码" />
  </p>
  <p>
    <a href="#功能">功能</a> ·
    <a href="#从源代码构建">从源代码构建</a> ·
    <a href="#开发">开发</a> ·
    <a href="#许可证">许可证</a>
  </p>
  <p><a href="README.md">English</a> · <strong>简体中文</strong></p>
</div>

---

<p align="center">
  <img src="docs/screenshots/first-light-workspace.jpg" alt="LarkDraw 原生矢量编辑工作区" width="100%" />
</p>

LarkDraw 是一款开源的 macOS 矢量设计软件，致力于复刻 Sketch 的核心设计流程。项目通过创作者与 AI 的持续对话协作开发。Metal 驱动画布支持编辑矢量图形，并可导入 Sketch 文档。

LarkDraw 是独立项目，与 Sketch 及其所有者无关联。人机协作描述的是软件的开发方式，运行 LarkDraw 无需连接 AI 服务。

## 功能

- 在原生 Mac 应用中创建和编辑矢量图形、路径、文本与画板。
- 通过检查器调整位置、布局、填充、边框及其他视觉属性。
- 导入 Sketch 文档，并继续编辑受支持的内容。
- 使用面向本地文档设计的 Metal 驱动画布。

Sketch 文档的兼容程度会因源文件使用的功能而有所不同。

## 从源代码构建

**环境要求：** Apple Silicon Mac、macOS 13 或更新版本，以及支持 Swift 6 的 Xcode。

克隆仓库并构建直接运行的 macOS 应用：

```bash
git clone https://github.com/shijizhi/larkdraw.git
cd larkdraw
xcodebuild \
  -project Packaging/Xcode/larkdraw.xcodeproj \
  -scheme larkdraw-direct \
  -configuration Direct \
  -destination 'generic/platform=macOS' \
  CODE_SIGNING_ALLOWED=NO build
```

也可以在 Xcode 中打开 `Packaging/Xcode/larkdraw.xcodeproj`，选择 `larkdraw-direct` 方案和 `Direct` 配置。

`Direct` 配置默认不启用 App Sandbox。GitHub 仓库仅发布源代码，不包含已签名且可直接安装的应用。

## 开发

运行 Swift 测试套件：

```bash
swift test
```

在 Apple Silicon Mac 上运行完整的本地发布检查：

```bash
bash scripts/check-mac-release.sh
```

贡献方式请参阅 [CONTRIBUTING.md](CONTRIBUTING.md)，安全问题请参阅 [SECURITY.md](SECURITY.md)，第三方许可说明请参阅 [LICENSES.md](LICENSES.md)。

## 许可证

LarkDraw 源代码使用 [MIT 许可证](LICENSE)，允许依照许可条款使用、修改、再分发和商业使用。作者也可以提供官方付费版本。第三方许可说明请参阅 [LICENSES.md](LICENSES.md)。

