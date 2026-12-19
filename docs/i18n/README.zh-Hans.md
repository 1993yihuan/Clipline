> Forked from [alejandrobujan/tendedero](https://github.com/alejandrobujan/tendedero)

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="../images/zh-Hans/hero-dark.png">
  <img src="../images/zh-Hans/hero-light.png" alt="Tendedero。截下来，复制好，统统挂起来晾着。一张便签和两张截图装在玻璃相框里，挂在 macOS 菜单栏下方的一根细绳上。">
</picture>

<h3 align="center"><a href="https://tendedero.app/?lang=zh-Hans">在 tendedero.app 上直接用浏览器试用&nbsp;&rsaquo;</a></h3>

<p align="center">
  免费开源。适用于 macOS 14 及以上。
  <br>
  <a href="https://github.com/1993yihuan/tendedero/releases/latest">下载&nbsp;&rsaquo;</a>
  &nbsp;&nbsp;
  <a href="#从源码构建">从源码构建&nbsp;&rsaquo;</a>
  <br><br>
  <a href="../../README.md">English</a>&nbsp;·&nbsp;<a href="README.es.md">Español</a>&nbsp;·&nbsp;<a href="README.gl.md">Galego</a>&nbsp;·&nbsp;<a href="README.fr.md">Français</a>&nbsp;·&nbsp;<a href="README.pt-BR.md">Português (Brasil)</a>&nbsp;·&nbsp;<a href="README.it.md">Italiano</a>&nbsp;·&nbsp;<a href="README.ja.md">日本語</a>&nbsp;·&nbsp;<a href="README.ko.md">한국어</a>&nbsp;·&nbsp;简体中文&nbsp;·&nbsp;<a href="README.tr.md">Türkçe</a>&nbsp;·&nbsp;<a href="README.az.md">Azərbaycanca</a>&nbsp;·&nbsp;<a href="README.hi.md">हिन्दी</a>&nbsp;·&nbsp;<a href="README.vi.md">Tiếng Việt</a>&nbsp;·&nbsp;<a href="README.el.md">Ελληνικά</a>&nbsp;·&nbsp;<a href="README.ru.md">Русский</a>
  <br>
  <sub>本文译自英文 README。如有出入，以英文版为准。</sub>
</p>

<br>

## 看不见，却够得着

你每截一张图、每复制一样东西，它都会挂到屏幕顶上的一根绳上。
把指针停在菜单栏中间，绳子就滑下来；移开，它就收起。
卡片会随指针轻柔进行 3D 倾斜，并在微风中轻轻晃动；你可以在「行为」设置页独立开关该动效（同时自动尊重 macOS 的「减弱动态效果」）。

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="../images/zh-Hans/demo-dark.gif">
  <img src="../images/zh-Hans/demo-light.gif" alt="指针停在上边缘，绳子带着一张便签和两张截图轻轻摇晃着滑下来，单击复制一张截图，指针离开后绳子收起。">
</picture>

<br>
<br>

## 每个动作都有手势

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="../images/zh-Hans/bento-dark.png">
  <img src="../images/zh-Hans/bento-light.png" alt="单击复制。长按标记。拖拽分享。松手放下。复制任何文字。在绳上搜索。">
</picture>

<br>
<br>

| | |
|:--|:--|
| 单击 | 立即复制（零延迟即时反馈；大图采用懒写入与后台预热，不阻塞主线程）。便签会连同原有样式复制文字。 |
| 长按 | 用「标记」打开。便签则打开来编辑。 |
| 双击 | 用「预览」打开。链接会在浏览器中打开。 |
| 用力点按 | 用「快速查看」看一眼。 |
| 在绳上横向拖拽卡片 | 在「已固定」或「未固定」分区内拖拽调整卡片顺序，支持 <kbd>⌘</kbd>&thinsp;<kbd>Z</kbd> 撤销。 |
| 拖进 App | 送一份副本过去。原图仍挂在绳上。 |
| 拖进文件夹 | 存在那儿。原图从绳上取下。 |
| 拖到废纸篓，或点叉 | 松手丢弃。 |
| 按住 Shift 点击 | 选择多张。菜单、<kbd>⌘</kbd>&thinsp;<kbd>C</kbd>、<kbd>⌫</kbd> 和拖拽都会作用于所选的全部。按 <kbd>Esc</kbd> 或普通点击即可清除选择。 |
| 指针在绳上时按 <kbd>⌘</kbd>&thinsp;<kbd>Z</kbd> | 撤销刚才的操作：丢弃、固定、重排或存储到桌面，整组选择也一并撤销。 |
| 指针在照片上时按 <kbd>空格</kbd> | 快速查看。 |
| 指针在照片上时按 <kbd>⌫</kbd> | 像点角上的按钮一样放开它。 |
| 右键点按卡片，选“共享” | 通过隔空投送、信息、邮件等发送。原图仍挂在绳上。 |
| 右键点按卡片，选“固定” | 留住它：它挂在绳结左边，用深空灰夹子夹着，新截图不会把它挤掉。 |
| 右键点按卡片，选“拿在手上” | 从绳上取下，工作时一直放在眼前。拿在手上的便签，文字可以选中。 |
| 在“访达”中右键点按图片或文本文件，选“挂到 Tendedero” | 把它固定挂到绳上。 |
| 打开「悬停时放大」后，指针停在照片上 | 在屏幕中央看大图。 |
| 指针停在菜单栏中间 | 在那一块屏幕上放下绳子。可在「设置 → 行为」或菜单中选择触发区域与等待时间。 |
| 左键点击菜单栏图标 | 打开图形化设置窗口（通用、来源、行为、快捷键、关于）。 |
| 右键（或按住 <kbd>⌃</kbd> 左键）点击菜单栏图标 | 打开快捷菜单。 |
| <kbd>⌃</kbd>&thinsp;<kbd>⌥</kbd>&thinsp;<kbd>T</kbd> | 显示或隐藏绳子。可在「设置 → 快捷键」中自定义 3 个全局快捷键槽位，支持组合键与双击 <kbd>⌥</kbd>&thinsp;<kbd>⌥</kbd> / <kbd>⌘</kbd>&thinsp;<kbd>⌘</kbd>。 |
| <kbd>⌃</kbd>&thinsp;<kbd>⌥</kbd>&thinsp;<kbd>F</kbd> | 在晾衣绳上搜索。 |
| <kbd>←</kbd>&thinsp;<kbd>→</kbd> 按任一快捷键后 | 沿着晾衣绳移动，固定的照片也包括在内。按 <kbd>↩</kbd> 复制高亮的那张。 |
| <kbd>⌘</kbd>&thinsp;<kbd>1</kbd>到<kbd>9</kbd> 按任一快捷键后 | 复制最新的几张之一：1 是最后到达的。按住 <kbd>⌘</kbd> 可看到编号。 |

<br>

## 桌面，终于清爽了

把截图交给 Tendedero<sup>1</sup>，它们就完全跳过桌面。
没有浮动缩略图。不用等五秒。拍下的瞬间即挂上绳，只有你拖出去的才会留下。

屏幕录制也会挂上绳，上面带一个播放按钮。按住即可剪辑。

同样的快捷键。同样的肌肉记忆。只是少了乱。

<br>

## 复制的文字、链接和图片也一样

在「设置 → 来源」（或菜单栏「挂上复制的内容」）中逐项打开，只要有一项开启，图标里的衬衫就会被填满。

复制的文字会挂成一张便签，就像装在同样玻璃相框里的一页「备忘录」：第一行是标题，
Markdown 按格式显示，代码保留原有的分行。从网页或富文本应用复制的 HTML / RTF 会自动在后台队列转换为浅色底可读样式，不阻塞界面主线程。网址会挂成链接，显示它的网站和路径。
按住 <kbd>⌃</kbd> 截图，或在「预览」中复制图片，它也会像其他内容一样挂上绳。

密码栏里的内容、密码管理器标为私密的内容，以及通过通用剪贴板从其他设备传来的内容，都不会被保留。

<br>

## 绳上的一切，一搜即得

按 <kbd>⌃</kbd>&thinsp;<kbd>⌥</kbd>&thinsp;<kbd>F</kbd> 然后输入。只有匹配的内容会留在绳上：
截图里的文字（挂上的那一刻就在你的 Mac 上识别），以及每张便签和每个链接里的文字。
按 <kbd>Return</kbd> 复制最新的匹配项。

<br>

## 图形化设置、首次安装引导与应用内更新

- **设置窗口**：提供「通用」「来源」「行为」「快捷键」「关于」五个分区，支持独立开关「卡片 3D 倾斜与微风动效」以及 3 个全局快捷键槽位（含双击 Option / Command）。
- **首次安装引导**：当 Tendedero 从 `/Applications` 之外的位置启动时，会提示移入或复制到「应用程序」文件夹，确保登录自启与自动更新可靠工作，并支持勾选「不再提示」。
- **应用内更新**：每 24 小时检查一次 `1993yihuan/tendedero` 的 GitHub Releases（可在「设置 → 关于」关闭自动检查），下载前核对官方 SHA-256 校验和，校验新包签名后原子替换，若新版本启动自检失败则自动回滚恢复旧版。

<br>

## 隐私是设计前提

没有账号。无任何遥测统计。
截图 OCR、缩略图缓存、便签与搜索完全在你的 Mac 本地运行，你截取或复制的任何内容都不会离开这台电脑。唯一的网络请求仅用于检查和下载 GitHub Releases 上的应用更新，且可在「设置 → 关于」中随时关闭。

<br>

## 技术规格

| | |
|:--|:--|
| **兼容性** | macOS 14 Sonoma 及以上，Universal Binary（`arm64` + `x86_64`）。 |
| **语言** | 英文与简体中文完整覆盖；另有 13 种社区语言基础本地化 |
| **技术栈** | Swift、AppKit 与 SwiftUI |
| **网络访问** | 仅用于检查与下载 GitHub Releases 应用更新（可关闭；本地内容零上传） |
| **价格** | 免费 |
| **许可** | 代码为 MIT。名称与图标不在授权范围内。 |

<br>

## 安装

从 [1993yihuan/tendedero 最新发布](https://github.com/1993yihuan/tendedero/releases/latest) 下载 `Tendedero-<VERSION>.dmg`，打开后把 `Tendedero.app` 拖进「应用程序」。

> **签名与权限说明**：本 Fork 预构建发行版当前采用 **ad-hoc 签名**（未接入 Apple Developer ID 公证）。首次打开若遇系统拦截，请在「系统设置 → 隐私与安全性」中点击「仍要打开」；此外由于无固定 Team ID，每次更新或重新构建后 macOS 可能会要求重新授予桌面或文件夹访问权限。

<br>

## 从源码构建

```sh
git clone https://github.com/1993yihuan/tendedero.git
cd tendedero
scripts/build-app.sh
open build/Tendedero.app
```

需要 Swift 工具链，Xcode 可选。若使用 macOS 27 的命令行工具，脚本会回退到随其一同安装的 macOS 26 SDK，因为新版 SDK 需要只有 Xcode 才带的 SwiftUI 宏插件。本地构建采用 ad-hoc 签名，所以每次重新构建后 macOS 都会再次询问桌面/文件夹访问权限。

<details>
<summary>应用内部</summary>
<br>

| 文件 | 作用 |
|:--|:--|
| `Sources/TendederoApp/main.swift`, `TendederoMain.swift` | 极简可执行入口，调用内部核心库 `TendederoCore` |
| `AppDelegate.swift`, `AppDelegate+MenuBar.swift`, `AppDelegate+RevealLoop.swift`, `AppDelegate+Shortcuts.swift`, `AppDelegate+Settings.swift`, `AppDelegate+Updates.swift` | 应用生命周期、左键打开设置/右键菜单、显隐轮询、全局快捷键、设置桥接与更新状态展示 |
| `RevealArea.swift`, `RevealOverlay.swift` | 决定绳子从菜单栏何处滑下，支持高亮预览与自定义手绘区域 |
| `LinePanel.swift`, `LineView.swift`, `PeggedView.swift` | 屏幕顶部透明面板、悬链线布局、玻璃相框、夹子、摇摆与微风 |
| `CardMotion.swift` | 卡片 3D 指针倾斜、2D 划过微风物理引擎与应用内动效偏好开关 |
| `GrabArea.swift` | 单击即复制、长按编辑、绳内拖拽重排与向外拖放 |
| `ScreenshotWatcher.swift`, `Inbox.swift`, `InboxSettings.swift` | 监听新截图、管理额外监听文件夹，并安全保存/恢复 macOS 截图设置 |
| `ClipboardWatcher.swift`, `ClipboardPhotoProvider.swift` | 监听剪贴板图片/文本/链接，后台异步清理 HTML/RTF，并提供懒加载剪贴板图片编码 |
| `NoteSheet.swift`, `Markdown.swift` | 把复制的文字和链接画成「备忘录」样式卡片并支持 Markdown 渲染 |
| `Markup.swift`, `Trim.swift`, `FullScreen.swift`, `CaptureFlight.swift` | 系统「标记」、录屏裁剪、全屏/桌面空间判断与飞入/坠落动画 |
| `Line.swift`, `Line+Reorder.swift`, `Line+Undo.swift`, `Line+Persistence.swift`, `ThumbnailCache.swift` | 绳子核心数据模型、重排状态机、`⌘Z` 撤销栈、持久化恢复与磁盘缩略图缓存 |
| `Held.swift`, `SearchIndex.swift`, `SearchBar.swift`, `Zoom.swift`, `Share.swift` | 拿在手上的独立浮窗、本地 OCR 搜索索引、搜索栏、悬停放大与系统共享 |
| `HotKey.swift`, `DoubleTapMonitor.swift` | 3 槽位 Carbon 全局快捷键与双击修饰键（`⌥⌥` / `⌘⌘`）监听 |
| `SettingsWindowController.swift`, `SettingsModel.swift`, `SettingsRootView.swift`, `SettingsTheme.swift`, `Settings*Page.swift` | 原生 SwiftUI 设置窗口及 5 个设置页面（通用、来源、行为、快捷键、关于） |
| `UpdatePolicy.swift`, `UpdateClient.swift`, `UpdateInstaller.swift`, `UpdateHelperScript.swift`, `UpdateModel.swift`, `UpdateCoordinator.swift`, `UpdatePromptView.swift`, `UpdateReminderPolicy.swift`, `UpdateDownloadLifecycle.swift`, `BundleOnDisk.swift` | GitHub Releases 检查器、SHA-256 校验下载器、带自动回滚的原子安装器与更新提醒策略 |
| `ApplicationsInstaller.swift` | 首次启动移入 `/Applications` 引导与「不再提示」偏好 |

应用图标与宣传图由 `scripts/make-icon.swift`、`scripts/make-dmg-background.swift` 与 `scripts/make-readme-art.swift` 在代码中绘制。
`scripts/make-dmg.sh` 负责构建发布用的通用版本化磁盘映像（`build/Tendedero-<VERSION>.dmg`）。

翻译文件位于 `Sources/Tendedero/Resources`，每种语言一个 `.lproj` 文件夹。
`swift scripts/check-strings.swift` 会检查字符串键是否一致。

</details>

<br>

---

<sub>
1. 首次启动时，Tendedero 会询问是否接管你的截图。如果同意，它会关闭浮动缩略图，并把新截图保存到「图片 › Tendedero」，或你在「设置 → 来源」/菜单栏「截图位置」中选取的文件夹，这两项设置也可以在 Cmd+Shift+5 的「选项」中找到。你原来的设置会被保存，并在退出 Tendedero 或关闭该选项时恢复。当有 App 处于全屏时，Tendedero 会自动隐藏。
</sub>

<br>
<br>

<p align="center">
  <img src="../images/icon.png" width="64" height="64" alt="">
  <br>
  <sub>代码采用 MIT 许可。Tendedero 这一名称与图标不在许可范围内，因此 fork 需要自备名称与图标。详见 <a href="../../LICENSE">LICENSE</a>。</sub>
  <br>
  <sub>最初由 <a href="https://alejandrobujan.com">Alejandro Buján</a> 设计与开发；当前 Fork 维护于 <a href="https://github.com/1993yihuan/tendedero">1993yihuan/tendedero</a>。</sub>
</p>
