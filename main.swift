// 运行.app — Windows 风格“运行”对话框（macOS）
// 全局快捷键 Option(⌥)+R 呼出窗口；浏览(B)... 选择文件；确定 运行。
import AppKit
import WebKit
import Carbon

func dbg(_ s: String) {
    let line = s + "\n"
    if let d = line.data(using: .utf8),
       let fh = FileHandle(forWritingAtPath: "/tmp/run_debug.log") {
        fh.seekToEndOfFile(); fh.write(d); try? fh.close()
    }
}

// MARK: - 全局热键 (Option+R) 回调

var hotKeyRef: EventHotKeyRef?
var hotKeyFireCount = 0
var hotKeyHandler: EventHandlerUPP? = { (_: EventHandlerCallRef?, _: EventRef?, _: UnsafeMutableRawPointer?) -> OSStatus in
    hotKeyFireCount += 1
    dbg("hotkey fired #\(hotKeyFireCount)")
    RunApp.show()
    return noErr
}
var hotKeyEventType = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))

// MARK: - 无边框但可成为 Key 窗口（否则键盘输入进不来）

final class KeyableWindow: NSWindow {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { true }
}

// MARK: - 应用主体

final class RunApp: NSObject, NSApplicationDelegate, WKScriptMessageHandler, WKNavigationDelegate {

    static var shared: RunApp!
    static var testPathScheduled = false
    static var testUsersScheduled = false
    var window: NSWindow!
    var webView: WKWebView!
    var runningProcesses: [Process] = []

    func applicationDidFinishLaunching(_ notification: Notification) {
        dbg("didFinishLaunching")
        RunApp.shared = self
        // 调试钩子：RUN_DARK=1 强制暗色外观（用于验证随主题切换，不动系统设置）
        if ProcessInfo.processInfo.environment["RUN_DARK"] == "1" {
            NSApp.appearance = NSAppearance(named: .darkAqua)
        }
        buildMenu()
        buildWindow()
        registerHotKey()
        monitorEscape()
        if ProcessInfo.processInfo.environment["RUN_WATCH"] == "1" {
            startValueWatchdog()
        }
        dbg("launch done, RUN_SHOW=\(ProcessInfo.processInfo.environment["RUN_SHOW"] ?? "-")")
        if ProcessInfo.processInfo.environment["RUN_SHOW"] == "1" {
            RunApp.show()
        }
    }

    // MARK: 菜单

    private func buildMenu() {
        let mainMenu = NSMenu()
        let appItem = NSMenuItem()
        mainMenu.addItem(appItem)
        let appMenu = NSMenu()
        appMenu.addItem(withTitle: "显示运行窗口", action: #selector(showWindowAction), keyEquivalent: "r")
        appMenu.addItem(NSMenuItem.separator())
        appMenu.addItem(withTitle: "关于 运行", action: #selector(NSApplication.orderFrontStandardAboutPanel(_:)), keyEquivalent: "")
        appMenu.addItem(NSMenuItem.separator())
        appMenu.addItem(withTitle: "退出 运行", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        appItem.submenu = appMenu

        // 编辑菜单：全选/拷贝/粘贴（⌘A / ⌘C / ⌘V），
        // 通过标准响应链转发给输入框（WKWebView 文本编辑）
        let editItem = NSMenuItem()
        mainMenu.addItem(editItem)
        let editMenu = NSMenu(title: "编辑")
        editMenu.addItem(withTitle: "全选", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        editMenu.addItem(withTitle: "拷贝", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        editMenu.addItem(withTitle: "粘贴", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        editItem.submenu = editMenu

        NSApp.mainMenu = mainMenu
    }

    @objc private func showWindowAction() {
        RunApp.show()
    }

    // MARK: 窗口

    private func buildWindow() {
        let rect = NSRect(x: 0, y: 0, width: 596, height: 250)
        window = KeyableWindow(contentRect: rect,
                          styleMask: [.borderless],
                          backing: .buffered,
                          defer: false)
        window.isOpaque = false
        window.backgroundColor = .clear
        window.hasShadow = false // 阴影由 CSS box-shadow 提供（云母面板）
        // 不可拖动（参考 Windows 运行框固定于左下角）
        window.isMovableByWindowBackground = false
        window.level = .floating
        window.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        window.isReleasedWhenClosed = false

        let config = WKWebViewConfiguration()
        let userContent = WKUserContentController()
        userContent.add(self, name: "runBridge")
        config.userContentController = userContent
        config.suppressesIncrementalRendering = false

        webView = WKWebView(frame: rect, configuration: config)
        webView.setValue(false, forKey: "drawsBackground")
        webView.autoresizingMask = [.width, .height]
        webView.navigationDelegate = self
        window.contentView = webView
        dbg("window built, screen=\(NSScreen.main?.frame ?? .zero)")

        let htmlURL = Bundle.main.url(forResource: "Run", withExtension: "html")
        dbg("htmlURL=\(String(describing: htmlURL))")
        guard let htmlURL = htmlURL else { return }
        webView.loadFileURL(htmlURL, allowingReadAccessTo: htmlURL.deletingLastPathComponent())
        window.center()
    }

    static func show() {
        guard let app = RunApp.shared else { dbg("show: shared nil"); return }
        dbg("show() called")
        NSApp.activate(ignoringOtherApps: true)
        app.window.makeKeyAndOrderFront(nil)
        app.window.orderFrontRegardless()
        // 强制显示在屏幕左下角，并对齐可见区域（visibleFrame 已排除底部 Dock 与顶部菜单栏），
        // 往上抬一点避免与 Dock 栏碰撞，留 10pt 边距
        let screen = app.window.screen ?? NSScreen.main
        if let vf = screen?.visibleFrame {
            app.window.setFrameOrigin(NSPoint(x: vf.origin.x + 10, y: vf.origin.y + 10))
            // 每次呼出都刷新屏幕高度（多屏/分辨率变化时保持准确）并重算窗口尺寸
            app.webView.evaluateJavaScript("window.__screenVH = \(vf.height); window.refreshLayout && window.refreshLayout();", completionHandler: nil)
        } else {
            app.window.setFrameOrigin(NSPoint(x: 20, y: 20))
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) {
            dbg("delayed: visible=\(app.window.isVisible) onActiveSpace=\(app.window.isOnActiveSpace) isActive=\(NSApp.isActive) frame=\(app.window.frame)")
        }
        if ProcessInfo.processInfo.environment["RUN_CAPTURE"] == "1" {
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
                guard let view = app.window.contentView else { return }
                let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds)!
                view.cacheDisplay(in: view.bounds, to: rep)
                if let data = rep.representation(using: .png, properties: [:]) {
                    try? data.write(to: URL(fileURLWithPath: "/tmp/run_capture.png"))
                    dbg("captured \(data.count) bytes")
                }
                app.webView.evaluateJavaScript("JSON.stringify({title: document.title, input: !!document.getElementById('run-input'), val: document.getElementById('run-input').value, selStart: document.getElementById('run-input').selectionStart, selEnd: document.getElementById('run-input').selectionEnd, okBtn: (document.getElementById('btn-ok')||{}).textContent, runBtns: document.querySelectorAll('.run-button').length, hint: !!document.querySelector('.hint-row'), dark: matchMedia('(prefers-color-scheme: dark)').matches})") { res, err in
                    dbg("dom: \(String(describing: res)) err=\(String(describing: err))")
                }
            }
        }
        // 让输入框重新获得焦点
        app.webView.evaluateJavaScript("var i=document.getElementById('run-input'); if(i) i.focus();", completionHandler: nil)
        // 打开对话框时自动填入上一次成功运行的内容并全选（浏览刚填过路径时跳过，避免覆盖）
        if app.skipAutoFill {
            app.skipAutoFill = false
            app.pendingAutoFill = nil
        } else if let last = app.loadHistory().first {
            dbg("autofill: last='\(last)'")
            app.pendingAutoFill = last
            app.tryAutoFill() // 页面已加载则立即生效；否则等 didFinish 再填
        } else {
            dbg("autofill: no history")
        }
        // 自测：验证 setInputValue 填充链路（RUN_TEST_FILL=1 时启用）
        if ProcessInfo.processInfo.environment["RUN_TEST_FILL"] == "1" {
            DispatchQueue.main.asyncAfter(deadline: .now() + 2.0) {
                app.webView.evaluateJavaScript("window.setInputValue('/tmp/测试 文件.txt'); document.getElementById('run-input').value") { res, err in
                    dbg("test-fill: value=\(String(describing: res)) err=\(String(describing: err))")
                }
            }
        }
        // 自测：验证顶部历史记录渲染（RUN_TEST_RECORD=1 时先记录两条，RUN_TEST_HIST=1 时检查渲染）
        if ProcessInfo.processInfo.environment["RUN_TEST_RECORD"] == "1" {
            app.recordSuccess("/Users/a12345678/hello.sh")
            app.recordSuccess("/Users/a12345678/Desktop")
        }
        if ProcessInfo.processInfo.environment["RUN_TEST_HIST"] == "1" {
            DispatchQueue.main.asyncAfter(deadline: .now() + 8.0) { // 等页面完全加载（冷启动约 5s）
                app.webView.evaluateJavaScript("(function(){var r={},i=document.getElementById('run-input');r.all=document.querySelectorAll('.history-item').length;r.histRightIcons=document.querySelectorAll('.history-item-history-icon').length;i.value='命令3';i.dispatchEvent(new Event('input'));r.filtered=document.querySelectorAll('.history-item').length;r.filterFirst=(document.querySelector('.history-item .history-item-text')||{}).textContent;i.value='';i.dispatchEvent(new Event('input'));r.backToAll=document.querySelectorAll('.history-item').length;r.okText=document.getElementById('btn-ok').textContent;r.placeholder=i.placeholder;r.scrollable=(function(){var l=document.getElementById('historyList');return l?l.scrollHeight>l.clientHeight:-1;})();return JSON.stringify(r);})()") { res, err in
                    dbg("test-hist: \(String(describing: res)) err=\(String(describing: err))")
                }
            }
        }
        if ProcessInfo.processInfo.environment["RUN_TEST_PATH"] == "1", !RunApp.testPathScheduled {
            RunApp.testPathScheduled = true
            DispatchQueue.main.asyncAfter(deadline: .now() + 8.0) {
                dbg("test-path: START")
                let home = NSHomeDirectory()
                dbg("test-path: '~' -> \(String(describing: app.pathQuery("~")?["items"] as? [String] ?? []))")
                dbg("test-path: '~/Desk' -> \(String(describing: app.pathQuery("~/Desk")?["items"] as? [String] ?? []))")
                dbg("test-path: '~/Desktop' kind=\(String(describing: app.pathQuery("~/Desktop")?["kind"] ?? "")) count=\(String(describing: (app.pathQuery("~/Desktop")?["items"] as? [String])?.count ?? 0))")
                dbg("test-path: '~/Desktop/'(带斜杠) kind=\(String(describing: app.pathQuery("~/Desktop/")?["kind"] ?? "")) count=\(String(describing: (app.pathQuery("~/Desktop/")?["items"] as? [String])?.count ?? 0))")
                dbg("test-path: '~/Desktop／'(全角斜杠) count=\(String(describing: (app.pathQuery("~/Desktop／")?["items"] as? [String])?.count ?? -1))")
                dbg("test-path: '~/Desktop//'(双斜杠) count=\(String(describing: (app.pathQuery("~/Desktop//")?["items"] as? [String])?.count ?? -1))")
                dbg("test-path: '/Users' count=\(String(describing: (app.pathQuery("/Users")?["items"] as? [String])?.count ?? -1))")
                dbg("test-path: '/Users/' count=\(String(describing: (app.pathQuery("/Users/")?["items"] as? [String])?.count ?? -1))")
                dbg("test-path: '//Users' count=\(String(describing: (app.pathQuery("//Users")?["items"] as? [String])?.count ?? -1))")
                dbg("test-path: '／Users'(全角开头) count=\(String(describing: (app.pathQuery("／Users")?["items"] as? [String])?.count ?? -1))")
                // UI 层复现修复：历史里有 /Users 开头的记录时，输入 /Users 仍应展开目录内容
                app.recordSuccess("/Users/a12345678/Desktop")
                app.webView.evaluateJavaScript("var i=document.getElementById('run-input'); i.value='/Users'; i.dispatchEvent(new Event('input'));") { _, _ in
                    DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) {
                        app.webView.evaluateJavaScript("JSON.stringify({val: document.getElementById('run-input').value, n: document.querySelectorAll('.history-item').length, first: (document.querySelector('.history-item .history-item-text')||{}).textContent})") { res, _ in
                            dbg("repro-Users-fixed: \(String(describing: res))")
                        }
                    }
                }
                dbg("test-path: '/Users/a12345678/Desktop'(无斜杠) kind=\(String(describing: app.pathQuery("/Users/a12345678/Desktop")?["kind"] ?? "")) items=\(String(describing: app.pathQuery("/Users/a12345678/Desktop")?["items"] as? [String] ?? []))")
                let t0 = Date()
                let q = app.pathQuery("/Users/a12345678/Desktop/")
                let dt = Date().timeIntervalSince(t0)
                dbg("test-path: '/Users/a12345678/Desktop/' 耗时=\(String(format: "%.2f", dt))s 项数=\((q?["items"] as? [String])?.count ?? 0) 首个图标b64长度=\((q?["icons"] as? [String])?.first?.count ?? 0)")
                // .app 检查：应视为可运行文件（dirs=false、应用专属图标、无 / 后缀）
                if let qh = app.pathQuery("~/") {
                    let items = qh["items"] as? [String] ?? []
                    let dirs = qh["dirs"] as? [Bool] ?? []
                    let icons = qh["icons"] as? [String] ?? []
                    for (i, it) in items.enumerated() {
                        if (it as NSString).pathExtension.lowercased() == "app" {
                            dbg("test-app: '\(it)' dirs=\(dirs.indices.contains(i) ? String(describing: dirs[i]) : "-1") iconLen=\(icons.indices.contains(i) ? icons[i].count : -1) isAppIcon=\(icons.indices.contains(i) ? icons[i] == app.iconBase64(for: (NSHomeDirectory() as NSString).appendingPathComponent(it), isDir: false) : false)")
                        }
                    }
                }
                dbg("test-path: 'xyzzy-no-such' -> \(String(describing: app.pathQuery("xyzzy-no-such")?["items"] as? [String] ?? []))")
                dbg("test-path: home=\(home)")
                // UI 联动：输入 ~/Desk 触发查询，读取列表；再点击条目验证继续浏览
                app.webView.evaluateJavaScript("var i=document.getElementById('run-input'); i.value='~/Desk'; i.dispatchEvent(new Event('input'));") { _, _ in
                    DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) {
                        app.webView.evaluateJavaScript("JSON.stringify(Array.prototype.slice.call(document.querySelectorAll('.history-item .history-item-text')).map(function(e){return e.textContent;}))") { res, err in
                            dbg("test-path-ui: \(String(describing: res)) err=\(String(describing: err))")
                        }
                        app.webView.evaluateJavaScript("var r=document.querySelector('.history-item'); if(r){r.click(); 'clicked';} else {'no-item';}") { res, _ in
                            DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) {
                                app.webView.evaluateJavaScript("JSON.stringify({val: document.getElementById('run-input').value, n: document.querySelectorAll('.history-item').length, first: (document.querySelector('.history-item .history-item-text')||{}).textContent})") { res2, _ in
                                    dbg("test-path-click: \(String(describing: res2))")
                                }
                                // 文件夹路径：无尾斜杠显示本身，带尾斜杠展示内容；结果行带左侧图标
                                app.recordSuccess("/Users/a12345678/Desktop")
                                app.webView.evaluateJavaScript("var i=document.getElementById('run-input'); i.value='/Users/a12345678/Desktop'; i.dispatchEvent(new Event('input'));") { _, _ in
                                    DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) {
                                        app.webView.evaluateJavaScript("JSON.stringify({val: document.getElementById('run-input').value, n: document.querySelectorAll('.history-item').length, first: (document.querySelector('.history-item .history-item-text')||{}).textContent, icons: document.querySelectorAll('.history-item-icon').length})") { res3, _ in
                                            dbg("test-dir-self: \(String(describing: res3))")
                                        }
                                        app.webView.evaluateJavaScript("var i=document.getElementById('run-input'); i.value='/Users/a12345678/Desktop/'; i.dispatchEvent(new Event('input'));") { _, _ in
                                            DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) {
                                                app.webView.evaluateJavaScript("JSON.stringify({val: document.getElementById('run-input').value, n: document.querySelectorAll('.history-item').length, icons: document.querySelectorAll('.history-item-icon').length, imgs: document.querySelectorAll('.history-item-icon img').length, rightIcons: document.querySelectorAll('.history-item-history-icon').length, first: (document.querySelector('.history-item .history-item-text')||{}).textContent})") { res4, _ in
                                                    dbg("test-dir-slash: \(String(describing: res4))")
                                                }
                                            }
                                        }
                                    }
                                }
                            }
                        }
                    }
                }
            }
        }
        // 独立验证：历史里有 /Users 开头的记录时，输入 /Users 应展开目录内容（kind=dir 覆盖历史）
        if ProcessInfo.processInfo.environment["RUN_TEST_USERS"] == "1", !RunApp.testUsersScheduled {
            RunApp.testUsersScheduled = true
            DispatchQueue.main.asyncAfter(deadline: .now() + 8.0) {
                app.recordSuccess("/Users/a12345678/Desktop")
                app.webView.evaluateJavaScript("var i=document.getElementById('run-input'); i.value='/Users'; i.dispatchEvent(new Event('input'));") { _, _ in
                    DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
                        app.webView.evaluateJavaScript("JSON.stringify({val: document.getElementById('run-input').value, n: document.querySelectorAll('.history-item').length, first: (document.querySelector('.history-item .history-item-text')||{}).textContent})") { res, err in
                            dbg("test-users: \(String(describing: res)) err=\(String(describing: err))")
                        }
                    }
                }
            }
        }
    }

    func hide() {
        window.orderOut(nil)
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        RunApp.show()
        return true
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        false // 常驻后台，等待 ⌥R
    }

    // MARK: 热键 (Carbon)

    private func registerHotKey() {
        InstallEventHandler(GetApplicationEventTarget(), hotKeyHandler, 1, &hotKeyEventType, nil, nil)
        let hotKeyID = EventHotKeyID(signature: OSType(0x52554E31), id: 1) // "RUN1"
        let status = RegisterEventHotKey(UInt32(kVK_ANSI_R), UInt32(optionKey), hotKeyID,
                                         GetApplicationEventTarget(), 0, &hotKeyRef)
        dbg("RegisterEventHotKey status=\(status)")
        if status != noErr {
            NSLog("RegisterEventHotKey failed: %d", status)
        }
    }

    private func monitorEscape() {
        NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            if event.keyCode == 53 { // Esc
                self.hide()
                return nil
            }
            // Windows 风格助记键：⌥O 聚焦"打开"输入框。
            // 必须带 Option 修饰，否则会直接输入字母。模态会话（报错弹窗）期间忽略。
            let mods = event.modifierFlags
            if mods.contains(.option) && !mods.contains(.command) && !mods.contains(.control) && !mods.contains(.function),
               NSApp.modalWindow == nil,
               let ch = event.charactersIgnoringModifiers?.lowercased() {
                if ch == "o" {
                    dbg("mnemonic: alt+O focus input")
                    self.webView.evaluateJavaScript("var i=document.getElementById('run-input'); if(i){ i.focus(); }", completionHandler: nil)
                    return nil
                }
            }
            return event
        }
    }

    // MARK: JS 桥接

    func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
        guard message.name == "runBridge",
              let body = message.body as? [String: Any],
              let type = body["type"] as? String else { return }
        dbg("bridge: type=\(type) value=\(body["value"] as? String ?? "")")
        switch type {
        case "close", "cancel":
            hide()
        case "browse":
            browse()
        case "run":
            runCommand(body["value"] as? String ?? "")
        case "getHistory":
            let js = "window.setHistory(" + jsonArrayString(loadHistory()) + ");"
            webView.evaluateJavaScript(js, completionHandler: nil)
        case "pathQuery":
            // 历史无匹配时，把输入当作路径：完整目录→展示内容；不完整→在最长完整目录前缀里搜索
            // 图标生成（NSWorkspace.icon）较慢，放到后台线程，避免卡住界面
            let raw = body["value"] as? String ?? ""
            dbg("pathQuery: begin '\(raw)'")
            iconQueue.async { [weak self] in
                guard let self = self else { return }
                let res = self.pathQuery(raw)
                DispatchQueue.main.async {
                    if let res = res {
                        if let data = try? JSONSerialization.data(withJSONObject: res, options: []),
                           let js = String(data: data, encoding: .utf8) {
                            self.webView.evaluateJavaScript("window.setPathResult(" + js + ");", completionHandler: nil)
                        }
                    } else {
                        self.webView.evaluateJavaScript("window.setPathResult(null);", completionHandler: nil)
                    }
                    dbg("pathQuery: done items=\((res?["items"] as? [String])?.count ?? 0) kind=\(res?["kind"] as? String ?? "-")")
                }
            }
        case "resize":
            if let v = body["value"] as? String, let h = Double(v) {
                // 窗口高度上限 = 屏幕可见高度 - 边距（与 JS 端 maxWindow 一致），撑满屏幕为止
                let screenH = window.screen?.visibleFrame.height ?? NSScreen.main?.visibleFrame.height ?? 800
                let maxH = max(140, screenH - 20)
                let newH = min(max(h, 140), maxH)
                var f = window.frame
                f.size.height = newH // 底边（左下角锚点）不动，只调高度
                window.setFrame(f, display: true)
            }
        default:
            break
        }
    }

    // MARK: 自动填充（上次成功运行内容 + 全选）

    private var pendingAutoFill: String? = nil

    private func tryAutoFill() {
        guard let last = pendingAutoFill else { return }
        let jsLast = jsonString(last)
        webView.evaluateJavaScript("if (window.setLastRun) { window.setLastRun(" + jsLast + "); document.getElementById('run-input').value; } else { null; }") { res, err in
            dbg("autofill: res=\(String(describing: res)) err=\(String(describing: err))")
            if let v = res as? String, v == last {
                self.pendingAutoFill = nil // 已填充成功
            }
        }
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        dbg("navigation didFinish")
        injectScreenHeight()
        tryAutoFill()
    }

    // 把屏幕可见高度注入 JS，用于计算"撑满屏幕"的窗口上限，并立即重算窗口尺寸
    private func injectScreenHeight() {
        if let vf = (window.screen ?? NSScreen.main)?.visibleFrame {
            webView.evaluateJavaScript("window.__screenVH = \(vf.height); window.refreshLayout && window.refreshLayout();", completionHandler: nil)
            dbg("injectScreenHeight: \(vf.height)")
        }
    }

    // MARK: 历史记录（最近运行成功）

    private let historyKey = "runHistory"
    private let historyLimit = 10
    private var skipAutoFill = false // 浏览刚填入路径时，下次 show() 跳过自动填充

    private func loadHistory() -> [String] {
        UserDefaults.standard.array(forKey: historyKey) as? [String] ?? []
    }

    private func recordSuccess(_ cmd: String) {
        var h = loadHistory()
        h.removeAll { $0 == cmd }
        h.insert(cmd, at: 0)
        if h.count > historyLimit { h = Array(h.prefix(historyLimit)) }
        UserDefaults.standard.set(h, forKey: historyKey)
        dbg("history: recorded '\(cmd)' total=\(h.count)")
        // 顶部历史记录实时刷新
        webView.evaluateJavaScript("window.setHistory(" + jsonArrayString(loadHistory()) + ");", completionHandler: nil)
    }

    private func jsonArrayString(_ arr: [String]) -> String {
        let data = try! JSONSerialization.data(withJSONObject: arr, options: [])
        return String(data: data, encoding: .utf8) ?? "[]"
    }

    // 单个字符串转合法 JS 字符串字面量（数组包装后剥掉首尾 [ ]）
    private func jsonString(_ s: String) -> String {
        var j = jsonArrayString([s])
        j.removeFirst()
        j.removeLast()
        return j
    }

    // MARK: 浏览

    private var browseSeq = 0
    private func browse() {
        browseSeq += 1
        let seq = browseSeq
        dbg("browse: [S\(seq)] begin")
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = false
        panel.prompt = "选择"
        panel.message = "选择要运行的程序、文件夹、文档或脚本"
        // 不用 beginSheetModal：无边框浮动窗口上 sheet 的模态会话可能不结束。
        // runModal 同步返回最稳。
        dbg("browse: [S\(seq)] opening panel (modal)")
        NSApp.activate(ignoringOtherApps: true)
        let response = panel.runModal()
        guard response == .OK, let url = panel.url else {
            dbg("browse: [S\(seq)] cancelled/failed response=\(response.rawValue)")
            return
        }
        let path = url.path
        // 注意：JSONSerialization 的顶层对象不允许是 String（会抛 ObjC 异常且无法用
        // Swift catch 捕获，在 WebKit 桥接层被静默吞掉，表现为"没反应"）。
        // 用数组包装再剥掉首尾 [ ]，得到合法 JS 字符串字面量。
        let data = try! JSONSerialization.data(withJSONObject: [path], options: [])
        var escaped = String(data: data, encoding: .utf8) ?? "\"\""
        escaped.removeFirst()
        escaped.removeLast()
        dbg("browse: [S\(seq)] picked path=\(path) escaped=\(escaped)")
        let js = "window.setInputValue(" + escaped + ");"
        dbg("browse: [S\(seq)] fill sent: \(js)")
        webView.evaluateJavaScript(js) { _, err in
            dbg("browse: [S\(seq)] fill result err=\(String(describing: err))")
        }
        skipAutoFill = true // 刚填了浏览路径，show() 不要覆盖成上次运行内容
        RunApp.show() // 选完后把窗口拉回前台，方便直接回车运行
    }

    // MARK: 输入框值看门狗（诊断用，RUN_WATCH=1 时每 2 秒上报一次变化）

    private var watchLastValue = ""
    private func startValueWatchdog() {
        Timer.scheduledTimer(withTimeInterval: 2.0, repeats: true) { _ in
            self.webView.evaluateJavaScript("document.getElementById('run-input').value") { res, err in
                if let v = res as? String, v != self.watchLastValue {
                    self.watchLastValue = v
                    dbg("watch: input.value=\(v)")
                    NSLog("watch: input.value=%@", v)
                }
            }
        }
    }

    // MARK: 路径查询（输入框内容当作路径浏览/搜索）

    // Finder 同款图标（混合策略 + 缓存）：
    // 目录→系统文件夹图标；.app→应用专属图标；其他文件→类型图标。
    // 避免对每个文件走 NSWorkspace.icon(forFile:)（首次懒加载绘制极慢）。
    private var iconCache: [String: String] = [:]
    private let iconQueue = DispatchQueue(label: "com.local.run.icon") // 串行：缓存访问安全

    private func iconBase64(for path: String, isDir: Bool) -> String {
        if let c = iconCache[path] { return c }
        let icon: NSImage
        let ext = (path as NSString).pathExtension.lowercased()
        if ext == "app" {
            // .app 是目录（bundle），但应显示应用专属图标而非文件夹图标
            icon = NSWorkspace.shared.icon(forFile: path)
        } else if isDir {
            icon = NSImage(named: NSImage.folderName) ?? NSWorkspace.shared.icon(forFile: path)
        } else {
            icon = NSWorkspace.shared.icon(forFileType: ext)
        }
        guard let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 32, pixelsHigh: 32,
                                         bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true,
                                         isPlanar: false, colorSpaceName: .deviceRGB,
                                         bytesPerRow: 0, bitsPerPixel: 0) else { return "" }
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
        icon.draw(in: NSRect(x: 0, y: 0, width: 32, height: 32), from: .zero, operation: .sourceOver, fraction: 1.0)
        NSGraphicsContext.restoreGraphicsState()
        guard let png = rep.representation(using: .png, properties: [:]) else { return "" }
        let b64 = png.base64EncodedString()
        iconCache[path] = b64
        return b64
    }

    private func withIcons(_ names: [String], in dir: String, dirs: [Bool], kind: String) -> [String: Any] {
        var icons: [String] = []
        for (i, name) in names.enumerated() {
            let p = (dir as NSString).appendingPathComponent(name)
            icons.append(iconBase64(for: p, isDir: dirs.indices.contains(i) ? dirs[i] : false))
        }
        return ["dir": dir, "kind": kind, "items": names, "dirs": dirs, "icons": icons]
    }

    private func pathQuery(_ raw: String) -> [String: Any]? {
        // 统一斜杠：全角斜杠／＼（输入法易产生）与反斜杠 \ 都转成半角 /
        let s = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "／", with: "/")
            .replacingOccurrences(of: "＼", with: "/")
            .replacingOccurrences(of: "\\", with: "/")
        guard !s.isEmpty else { return nil }
        // 完整目录路径：必须带末尾斜杠才展示里面内容；不带斜杠则显示它本身
        let hasTrailingSlash = s.hasSuffix("/")
        let fm = FileManager.default
        let home = NSHomeDirectory()
        // 绝对路径（/ 或 ~ 开头）直接展开；否则基于主目录解析
        var full: String
        if s.hasPrefix("/") || s.hasPrefix("~") {
            full = (s as NSString).expandingTildeInPath
        } else {
            full = (home as NSString).appendingPathComponent(s)
        }
        full = (full as NSString).standardizingPath

        var isDir: ObjCBool = false
        if fm.fileExists(atPath: full, isDirectory: &isDir) {
            if isDir.boolValue {
                if hasTrailingSlash {
                    // 完整目录 + 末尾斜杠：展示该目录的内容
                    let items = (try? fm.contentsOfDirectory(atPath: full)) ?? []
                    let sorted = items.sorted { $0.localizedCaseInsensitiveCompare($1) == .orderedAscending }
                    var dirs: [Bool] = []
                    for it in sorted {
                        var d: ObjCBool = false
                        fm.fileExists(atPath: (full as NSString).appendingPathComponent(it), isDirectory: &d)
                        // .app 是目录但视为可运行文件：不加 / 后缀、不展开、用应用图标
                        let isApp = (it as NSString).pathExtension.lowercased() == "app"
                        dirs.append(d.boolValue && !isApp)
                    }
                    return withIcons(sorted, in: full, dirs: dirs, kind: "dir")
                } else {
                    // 完整目录无末尾斜杠：显示它本身（单条，不展开）
                    let name = (full as NSString).lastPathComponent
                    let isApp = (name as NSString).pathExtension.lowercased() == "app"
                    return withIcons([name],
                                     in: (full as NSString).deletingLastPathComponent,
                                     dirs: [!isApp],
                                     kind: "self")
                }
            } else {
                // 完整文件路径：返回单条
                return withIcons([(full as NSString).lastPathComponent],
                                 in: (full as NSString).deletingLastPathComponent,
                                 dirs: [false],
                                 kind: "file")
            }
        }
        // 不完整路径：向上找最长存在的目录前缀，在其中搜索不完整部分
        var dir = full
        while !fm.fileExists(atPath: dir) {
            let parent = (dir as NSString).deletingLastPathComponent
            if parent == dir { break }
            dir = parent
        }
        guard fm.fileExists(atPath: dir) else { return nil }
        let rest: String
        if full.count > dir.count {
            rest = String(full.dropFirst(dir.count + 1))
        } else {
            rest = ""
        }
        let items = (try? fm.contentsOfDirectory(atPath: dir)) ?? []
        let matched: [String]
        if rest.isEmpty {
            matched = items
        } else {
            let q = rest.lowercased()
            matched = items.filter { $0.lowercased().hasPrefix(q) }
        }
        let sorted = matched.sorted { $0.localizedCaseInsensitiveCompare($1) == .orderedAscending }
        var dirs: [Bool] = []
        for it in sorted {
            var d: ObjCBool = false
            fm.fileExists(atPath: (dir as NSString).appendingPathComponent(it), isDirectory: &d)
            let isApp = (it as NSString).pathExtension.lowercased() == "app"
            dirs.append(d.boolValue && !isApp)
        }
        return withIcons(sorted, in: dir, dirs: dirs, kind: "partial")
    }

    // MARK: 运行

    private func runCommand(_ raw: String) {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty { hide(); return }

        // URL
        let lower = trimmed.lowercased()
        if lower.hasPrefix("http://") || lower.hasPrefix("https://") || lower.hasPrefix("ftp://") || lower.hasPrefix("file://") {
            if let url = URL(string: trimmed) { NSWorkspace.shared.open(url) }
            recordSuccess(trimmed)
            hide()
            return
        }

        let path = (trimmed as NSString).expandingTildeInPath
        var isDir: ObjCBool = false
        let fm = FileManager.default
        guard fm.fileExists(atPath: path, isDirectory: &isDir) else {
            let alert = NSAlert()
            alert.messageText = "macOS 找不到文件 '\(path)'。请确定文件名是否正确后，再试一次。"
            alert.alertStyle = .warning
            alert.addButton(withTitle: "确定")
            NSApp.activate(ignoringOtherApps: true)
            alert.runModal()
            // 报错后把输入框内容全选，方便直接键入覆盖
            webView.evaluateJavaScript("var i=document.getElementById('run-input'); if(i){ i.focus(); i.select(); document.getElementById('run-input').selectionStart + ',' + document.getElementById('run-input').selectionEnd; } else { 'no-input'; }") { res, _ in
                dbg("notfound-select: \(String(describing: res))")
            }
            return
        }

        let url = URL(fileURLWithPath: path)
        if isDir.boolValue || url.pathExtension.lowercased() == "app" {
            NSWorkspace.shared.open(url)          // 文件夹 / .app
        } else if fm.isExecutableFile(atPath: path) {
            let p = Process()                     // 可执行文件直接启动
            p.executableURL = url
            do {
                try p.run()
                runningProcesses.append(p)
            } catch {
                NSWorkspace.shared.open(url)
            }
        } else {
            NSWorkspace.shared.open(url)          // 其他文件用默认应用打开
        }
        recordSuccess(trimmed)
        hide()
    }
}

// MARK: - 入口

let app = NSApplication.shared
let delegate = RunApp()
app.delegate = delegate
app.setActivationPolicy(.regular)
app.run()
