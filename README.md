# FinderPlus

<img src="resources/AppIcon.png" width="112" alt="FinderPlus">

一个独立的 macOS 原生文件管理器。以系统访达的操作习惯为基础，补充更高效的文件浏览和整理功能。项目使用 SwiftUI、AppKit 与 Foundation，不依赖 Electron 或 WebView。

## 第一阶段（0.1.0）

- 原生窗口、侧边栏和系统工具栏，自动跟随 macOS 浅色 / 深色与强调色。
- 多标签页，各自保留目录历史、搜索和选择；前进、后退、上级目录。
- 收藏夹、常用位置、按需展开目录树；可点击路径栏和输入路径（支持 `~`）。
- 原生列表、多选、列排序和图标网格；当前文件夹搜索和隐藏文件切换。
- 使用系统文件图标、Quick Look 预览、在访达中显示、复制文件路径。
- 新建文件夹、重命名、通过系统剪贴板复制或移动文件、移到废纸篓。
- 不自动覆盖重名文件，不提供永久删除；文件系统错误显示给用户。
- 文件信息侧栏、状态栏；文件目录读取和文件操作在后台执行。

## 在 Mac 上运行

要求 macOS 12（Monterey）及以上，Xcode 15 / Swift 5.9 或更新版本。

```bash
git clone https://github.com/ChongyangWu/finder-plus.git
cd finder-plus
swift run FinderPlus
```

构建应用：

```bash
swift test
bash scripts/package.sh
open dist/FinderPlus-0.1.0-universal.dmg
```

打包产物采用临时（ad hoc）签名，供本地开发测试，不是已通过 Apple 公证的正式发行版本。请勿为运行未知软件关闭系统全局安全设置。GitHub Actions 用真实 macOS runner 编译、运行单元测试并生成适用于 Apple Silicon 与 Intel Mac 的通用 DMG 安装镜像。在 [Actions](https://github.com/ChongyangWu/finder-plus/actions) 的成功构建中下载 FinderPlus-universal-dmg 制品，解压外层 ZIP 后打开 DMG，把 FinderPlus.app 拖入 Applications。

## 操作习惯

| 操作 | 快捷键 |
| --- | --- |
| 新标签页 | ⌘T |
| 后退 / 前进 | ⌘[ / ⌘] |
| 打开 / 上一级 | ⌘↓ / ⌘↑ |
| 前往文件夹 | ⇧⌘G |
| 新建文件夹 | ⇧⌘N |
| 复制 / 粘贴 | ⌘C / ⌘V |
| 将复制的项目移动到此处 | ⌥⌘V |
| 隐藏文件 | ⇧⌘. |
| 快速查看（列表） | Space |
| 重命名（列表） | Return |
| 移到废纸篓 | ⌘Delete |
| 刷新 | ⌘R |

## 设计与架构

- [设计原则和后续路线](docs/design.md)
- `FinderCore`：目录元数据、路径、安全文件操作、导航历史及单元测试。
- `FinderPlus`：原生 App 生命周期、浏览界面、窗口状态与系统集成。

当前为持续开发中的版本。构建目标为 macOS 12.0，CI 同时检查 arm64 与 x86_64 Mach-O 的最低系统版本；仍需要在真实 Monterey 与较新 macOS 上验收界面、键盘焦点、Quick Look 和大目录性能。

更多质量与兼容性说明见 [开发与验收](docs/quality.md)。
