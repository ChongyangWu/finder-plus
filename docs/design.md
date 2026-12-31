# 产品设计

## 定位

不是把 Windows 资源管理器移植到 Mac，而是一个更适合高效整理文件的 Mac 原生应用。以 [Apple HIG](https://developer.apple.com/design/human-interface-guidelines/designing-for-macos) 为基础。

- 顶部：系统标题栏与工具栏，后退、前进、视图切换、搜索、更多操作；不用自绘红黄绿按钮。
- 左侧：系统侧栏，常用目录优先、收藏与位置、可按需展开目录树。
- 中间：标签页和原生文件浏览区域。默认列表，网格可切换；单击选择、双击打开，保留 Command/Shift 多选。
- 右侧：按需显示详情，而不是默认占用大量内容空间。
- 底部：路径与状态，点击对应路径层级导航。
- 视觉：系统材质、语义色、SF Symbols、系统文件图标。保留窗口大小、深色模式、键盘和系统无障碍的原生行为；不添加非必要渐变、光晕或大量动画。

## 参考项目

- [LeafFiles](https://github.com/LeafFiles/LeafFiles)：多标签、文件分类、分屏与文件整理的功能广度值得参考。其当前主线使用带商业使用限制的自定义授权，本项目不复用其代码、素材或品牌。
- [FinderExplorer](https://github.com/cnwutianhao/finder-explorer)：路径输入、树形目录、按列排序及系统文件操作值得参考。MIT 许可；本项目独立编写，不复制其实现。
- [Apple HIG 文件管理](https://developer.apple.com/design/human-interface-guidelines/file-management)：采用系统文件管理习惯和可发现菜单。

## 后续路线（未实现）

1. 多窗格：文件夹双栏、跨窗格拖放、同卷移动/跨卷复制、冲突处理和撤销。
2. 预览与组织：图片缩略图、Get Info、系统标签、目录监听和恢复会话。
3. 搜索与效率：Spotlight、全局分类浏览、批量重命名、压缩预览、挂载卷动态更新。
4. 扩展：按用户需要选择 Android MTP、空间可视化、微信附件整理；清理永远先预览，不自动删除。
5. 分发：测试真实 Apple Silicon/Intel Mac，应用图标、版本签名、公证与 DMG。

## 验收边界

第一阶段不修改系统 Finder，不请求全盘访问，不绕过系统隐私权限；拒绝读取时展示错误。复制、移动和改名不覆盖目标，废纸篓操作需确认。批量任务失败时，已完成的项目保持原状、刷新并通知错误；完整事务与撤销待后续实现。
