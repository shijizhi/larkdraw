# Metal 画布 Live Resize 问题总结

## 现象

窗口进行大范围 resize 时，画布中的组件曾出现以下现象：

- 组件整体放大、缩小或向某个方向短暂位移。
- resize 结束后恢复到正确位置和尺寸。
- 直接移动组件或触发重绘后，画面立即恢复正常。
- 所有组件同时发生变化，但文档中的组件坐标并没有变化。

## 排查方法

排查过程中不能先修改 viewport、组件尺寸或中心点。应先固定一个具体组件，例如 artboard，分别记录：

- 文档模型中的 `bounds`。
- 组件的 `transform`。
- 经过 viewport 转换后的 view 坐标。
- 组件所在画布相对窗口的位置。
- Metal layer 的 model geometry 与 presentation geometry。

本次日志显示 artboard 的 `bounds`、`transform`、view 坐标、viewport origin 和 zoom 全程不变。变化的是 `CAMetalLayer` 的 presentation 状态，以及窗口 resize 过程中已提交 drawable 的显示几何。

因此，视觉上移动的不是 artboard 实体，而是已经渲染完成并由显示层承载的 drawable 内容。

## 根因

`MTKView` 在 macOS 上由 `CAMetalLayer` 管理 drawable。Metal 场景坐标与窗口显示几何属于两条不同的链路：

```text
文档 / viewport / Metal vertices
    -> Metal command buffer
    -> CAMetalDrawable
    -> CAMetalLayer / Core Animation presentation
    -> AppKit window
```

live resize 时，窗口和 Core Animation layer 的几何变化可能先于新的 Metal drawable 到达显示器。此时 compositor 会继续显示旧 drawable，并按照新的 layer bounds 合成，表现为旧内容被拉伸或发生短暂位移。

这不是业务层保存的快照，也不是 artboard 被重新计算，而是 drawable 的 presentation 与 layer geometry 没有同步。

## 公开方案结论

Tristan Hume 的 [Glitchless Metal Window Resizing](https://thume.ca/2019/06/19/glitchless-metal-window-resizing/) 对 macOS `MTKView` live resize 做了专门复现。文章验证了以下结论：

- 单独调整 `contentsGravity` 只能隐藏部分问题，不能保证无 glitch。
- 单独设置 `presentsWithTransaction` 也不够。
- 需要让 Metal drawable 的 presentation 与 Core Animation transaction 同步。
- command buffer 提交后，应等待 command buffer 已被调度，再调用 drawable 的 `present()`。

## 当前实现原则

`CanvasMetalView` 使用自定义 `NSView` backing `CAMetalLayer`，并采用以下配置：

```swift
layerContentsRedrawPolicy = .duringViewResize
layerContentsPlacement = .scaleAxesIndependently

metalLayer.autoresizingMask = [.layerWidthSizable, .layerHeightSizable]
metalLayer.needsDisplayOnBoundsChange = true
metalLayer.presentsWithTransaction = true
```

drawable 尺寸在 `setFrameSize` 中根据 backing scale 更新。绘制由 `CALayerDelegate.display(_:)` 驱动，Metal presentation 顺序必须保持为：

```swift
commandBuffer.commit()
commandBuffer.waitUntilScheduled()
drawable.present()
```

不要改回：

```swift
commandBuffer.present(drawable)
commandBuffer.commit()
```

也不要用以下方式掩盖问题：

- resize 期间修改 artboard 坐标或尺寸。
- resize 期间同步 viewport 中心点。
- 通过保存画布快照再缩放来过渡。
- 只依赖 `contentsGravity = .topLeft`。
- 在 `layout()` 中额外主动绘制并等待 presentation layer 追赶。

## 回归检查

修改 resize 相关代码时，按以下顺序验证：

1. 固定一个 artboard，确认模型 `bounds` 和 view 坐标不变。
2. 确认 viewport origin 和 zoom 不因窗口 resize 改变。
3. 确认绘制仍然全部进入 Metal drawable，没有 AppKit 绘制画布内容。
4. 确认 `presentsWithTransaction` 与 `waitUntilScheduled()` 保持配套。
5. 进行大范围 live resize，检查组件是否出现拉伸、位移或结束时瞬间回弹。

临时诊断日志只用于定位问题，不应长期保留在运行时代码中；需要重新调查时，应优先增加单个固定组件和 presentation geometry 的最小日志集合。
