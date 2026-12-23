# 运行（macOS 仿 Windows 运行框）


[![License: MITNC-1.0](https://img.shields.io/badge/License-MITNC--1.0-red.svg)](https://github.com/the-shop/mitnc/blob/main/LICENSE)

一个 macOS 菜单栏外的「运行」对话框：按下 **⌥ Option + R** 呼出，像 Windows 的 Win+R 一样快速启动程序、打开文件/文件夹/网址，附带路径浏览与历史记录。

## 特性

- **⌥R 全局快捷键**呼出对话框（Carbon 热键，无需辅助功能权限）
- **Win11 云母（Mica）风格**：半透明面板 + 实时模糊桌面背景，随系统明暗主题自动切换
- **顶部历史记录**：最近运行的成功命令（持久化，上限 10 条），点击即填入；输入框为空显示全部，键入时实时过滤
- **路径浏览**：历史无匹配时把输入当作路径——
  - 完整目录 + 末尾斜杠（如 `~/Desktop/`）→ 展示该目录内容
  - 完整目录无斜杠（如 `~/Desktop`）→ 显示它本身
  - 不完整路径（如 `~/Desk`）→ 在最长完整目录前缀里前缀搜索
  - 完整文件路径 → 显示该文件，回车即可运行
- **Finder 同款图标**：文件夹/文件类型/应用专属图标
- 运行能力：`.app` 启动、可执行文件直接执行、其他文件用默认应用打开、URL 打开；自动填充上次运行内容并全选
- 窗口固定屏幕左下角（避开 Dock），不可拖动，Esc/取消关闭

## 使用

```bash
./build.sh            # 产出 build/运行.app
open build/运行.app    # 启动（或拖入应用程序文件夹 / 加入登录项常驻）
```

启动后按 **⌥R** 呼出对话框。

## 结构

| 文件 | 说明 |
|---|---|
| `main.swift` | 应用主体：热键、窗口、历史、路径查询桥接 |
| `Run.html` | 对话框界面（Win11 云母样式，JS 桥接交互） |
| `Info.plist` | 应用配置 |
| `AppIcon.icns` | 应用图标 |
| `build.sh` | 一键构建脚本 |

## 环境

- macOS 12.0+
- 需要 Xcode 命令行工具（`swiftc`）

## License

本项目采用 [MIT + NO CLAUDE License (MITNC-1.0)](./LICENSE) 许可协议（SPDX: `LicenseRef-MITNC-1.0`）。

