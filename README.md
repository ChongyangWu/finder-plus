# FinderPlus

<img src="resources/AppIcon.png" width="112" alt="FinderPlus">

一个独立的 macOS 原生文件管理器。以系统访达的操作习惯为基础，补充更高效的文件浏览和整理功能。项目使用 SwiftUI、AppKit 与 Foundation，不依赖 Electron 或 WebView。

## 界面截图

以下为 FinderPlus 实际运行界面，使用演示文件夹截图。

**浅色模式 · 列表浏览**

![FinderPlus 浅色模式列表](docs/screenshots/finderplus-light.png)

**深色模式 · 图标浏览**

![FinderPlus 深色模式图标](docs/screenshots/finderplus-dark.png)

## 第一阶段（0.1.0）

- 原生窗口、侧边栏和系统工具栏，自动跟随 macOS 浅色 / 深色与强调色。
- 多标签页，各自保留目录历史、搜索和选择；前进、后退、上级目录。
- 收藏夹、常用位置、按需展开目录树；可点击路径栏和输入路径（支持 `~`）。
- 原生列表、多选、列排序和图标网格；当前文件夹搜索和隐藏文件切换。
- 使用系统文件图标、Quick Look 预览、在访达中显示、复制文件路径。
- 新建文件夹、重命名、通过系统剪贴板复制或移动文件、移到废纸篓。
- 不自动覆盖重名文件，不提供永久删除；文件系统错误显示给用户。
- 文件信息侧栏、状态栏；文件目录读取和文件操作在后台执行。

## 安装 FinderPlus

运行预编译安装包要求 **macOS 12.0（Monterey）或更新版本**，支持 Apple Silicon 与 Intel Mac，无需安装 Xcode。

1. 打开 [GitHub Actions](https://github.com/ChongyangWu/finder-plus/actions)，选择成功的构建，在 Artifacts 中下载对应版本。旧版 [0.1.0 通用包（已验证）](https://github.com/ChongyangWu/finder-plus/actions/runs/52939732036) 保留可用。
2. 解压 ZIP，打开其中的 FinderPlus DMG。
3. 将 FinderPlus.app 拖到 Applications。

| 安装包（以 0.1.0 为例） | 适用设备 |
| --- | --- |
| `FinderPlus-0.1.0-arm64.dmg` | Apple Silicon Mac（M 系列） |
| `FinderPlus-0.1.0-x86_64.dmg` | Intel Mac |
| `FinderPlus-0.1.0-universal.dmg` | Apple Silicon 和 Intel；不确定芯片时选择此项 |

三个版本均以 macOS 12.0 为最低运行目标。每个安装包附带 SHA-256 校验文件。

此版本采用开发用 ad hoc 签名，尚未经过 Apple 公证。请勿为运行软件关闭系统全局安全设置。

## 从源码构建

开发环境需要 Xcode 15 / Swift 5.9 或更新版本，使用与 Xcode 对应的受支持 macOS（例如 Xcode 15.0.x 需 macOS 13.5+）。开发工具的最低系统要求与 FinderPlus 的运行目标不同。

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

[GitHub Actions](https://github.com/ChongyangWu/finder-plus/actions) 自动编译、运行单元测试、校验各架构最低系统版本，分别生成三种 DMG。CI 只上传安装镜像及校验文件，不再重复生成界面截图。

版本管理使用根目录 `VERSION`（格式为 `主版本.次版本.修订版本`）。修改该文件后提交即可构建新版本。正式版本可以推送与 VERSION 一致的标签（例如 `v0.2.0`），流水线会校验标签与版本号一致，并以实际版本号命名安装包和制品。不同版本不会使用同一个文件名。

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

