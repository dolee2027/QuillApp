// Copyright 2026 Quill contributors
//
// Licensed under the Apache License, Version 2.0 (the "License");
// you may not use this file except in compliance with the License.
// You may obtain a copy of the License at
//
//     http://www.apache.org/licenses/LICENSE-2.0
//
// Unless required by applicable law or agreed to in writing, software
// distributed under the License is distributed on an "AS IS" BASIS,
// WITHOUT WARRANTIES OR CONDITIONS OF ANY KIND, either express or implied.
// See the License for the specific language governing permissions and
// limitations under the License.

import SwiftUI
import AppKit
import QuartzCore

@MainActor
final class FocusController {
    weak var window: NSWindow?
    private var savedFrame: NSRect?
    private var savedStyleMask: NSWindow.StyleMask?
    private var savedLevel: NSWindow.Level?
    private var savedPresentation: NSApplication.PresentationOptions?
    private var savedMovable = true
    private var usesNativeFullScreen = false
    private var configured = false
    /// 普通窗口下自动隐藏的顶部 chrome（系统菜单栏 / 红绿灯 / TopBar）是否处于收起状态。
    private var normalChromeHidden = false
    /// 最大化窗口收起顶部 chrome 前的原始 frame，恢复时还原。
    private var savedNormalFrame: NSRect?
    private var closeObserver: NSObjectProtocol?
    /// 专注态窗口铺满屏幕时，为刘海屏摄像头区域让出的顶部高度（含少量间距）；无刘海屏为 0。
    private(set) var topSafeInset: CGFloat = 0

    /// 刘海屏顶部摄像头区域高度；非刘海屏或无法读取时返回 0。
    private static func topSafeInset(for screen: NSScreen) -> CGFloat {
        let notch = screen.safeAreaInsets.top
        return notch > 0.5 ? notch + 10 : 0
    }

    var isActive: Bool {
        savedFrame != nil || usesNativeFullScreen
    }

    func attach(window: NSWindow, background: NSColor) {
        if self.window !== window || !configured {
            self.window = window
            configured = true
            window.title = "Quill"
            window.titlebarAppearsTransparent = true
            window.titleVisibility = .hidden
            window.styleMask.insert(.fullSizeContentView)
            // 不再整窗可拖动：否则在侧栏拖动小节会变成移动窗口。改为只允许从顶部栏空白处拖动。
            window.isMovableByWindowBackground = false
            window.minSize = NSSize(width: 980, height: 660)
            if !window.styleMask.contains(.fullScreen) {
                window.collectionBehavior = [.fullScreenNone]
            }
            window.acceptsMouseMovedEvents = true
            window.setFrameAutosaveName("QuietWriteMainWindow")
            // 关窗前还原普通 chrome，避免扩展后的 frame 被窗口自动保存写进偏好设置。
            if let closeObserver { NotificationCenter.default.removeObserver(closeObserver) }
            closeObserver = NotificationCenter.default.addObserver(forName: NSWindow.willCloseNotification, object: window, queue: .main) { [weak self] _ in
                Task { @MainActor in self?.restoreNormalChromeBeforeTerminate() }
            }
        } else if !isActive, !window.styleMask.contains(.fullScreen), window.collectionBehavior.contains(.fullScreenPrimary) {
            // Focus mode is the only full-screen presentation; keep native full screen disabled.
            window.collectionBehavior = [.fullScreenNone]
        }
        window.backgroundColor = background
    }

    func setBackground(_ color: NSColor) {
        window?.backgroundColor = color
    }

    // MARK: - 普通模式顶部 chrome 自动隐藏

    /// 鼠标离开顶部后收起系统菜单栏（autoHideMenuBar）、窗口红绿灯按钮；
    /// 最大化窗口同时把顶边临时补到屏幕顶部，避免菜单栏位置露出桌面。
    /// 仅普通窗口生效，专注模式由 `enter()` / `exit()` 自己管理窗口形态与演示选项。
    func setNormalChromeHidden(_ hidden: Bool) {
        guard let window, configured, !isActive else { return }
        guard hidden != normalChromeHidden else { return }
        normalChromeHidden = hidden
        if hidden {
            if let screen = window.screen ?? NSScreen.main {
                let visible = screen.visibleFrame
                let frame = window.frame
                let maximized = abs(frame.minX - visible.minX) < 1
                    && abs(frame.minY - visible.minY) < 1
                    && abs(frame.width - visible.width) < 1
                    && abs(frame.maxY - visible.maxY) < 1
                let delta = screen.frame.maxY - frame.maxY
                if maximized, delta > 1 {
                    savedNormalFrame = frame
                    var target = frame
                    target.size.height += delta
                    window.setFrame(target, display: true)
                }
            }
            setTrafficLightsHidden(true)
            if !NSApp.presentationOptions.contains(.autoHideMenuBar) {
                NSApp.presentationOptions.insert(.autoHideMenuBar)
            }
        } else {
            if NSApp.presentationOptions.contains(.autoHideMenuBar) {
                NSApp.presentationOptions.remove(.autoHideMenuBar)
            }
            setTrafficLightsHidden(false)
            if let frame = savedNormalFrame {
                savedNormalFrame = nil
                window.setFrame(frame, display: true)
            }
        }
    }

    /// 退出应用前还原普通窗口 chrome，避免扩展后的 frame 被自动保存。
    func restoreNormalChromeBeforeTerminate() {
        guard !isActive else { return }
        setNormalChromeHidden(false)
        setTrafficLightsHidden(false)
        normalChromeHidden = false
    }

    private func setTrafficLightsHidden(_ hidden: Bool) {
        guard let window else { return }
        for kind in [NSWindow.ButtonType.closeButton, .miniaturizeButton, .zoomButton] {
            window.standardWindowButton(kind)?.isHidden = hidden
        }
    }

    func enter() {
        guard let window, !isActive, let screen = window.screen ?? NSScreen.main else { return }
        // 进入专注前先还原普通模式的 chrome，保证 savedPresentation / savedFrame 记录干净。
        setNormalChromeHidden(false)
        // If the window is already in macOS native full screen, adopt that as-is. Rewriting
        // styleMask to clear the fullScreen bit outside a transition raises an AppKit exception.
        if window.styleMask.contains(.fullScreen) {
            usesNativeFullScreen = true
            topSafeInset = 0
            window.acceptsMouseMovedEvents = true
            if window.isVisible { window.makeKeyAndOrderFront(nil) }
            return
        }
        savedFrame = window.frame
        savedStyleMask = window.styleMask
        savedLevel = window.level
        savedPresentation = NSApp.presentationOptions
        savedMovable = window.isMovableByWindowBackground
        window.styleMask = [.borderless]
        window.isMovableByWindowBackground = false
        window.level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.mainMenuWindow)) + 1)
        window.hasShadow = false
        window.acceptsMouseMovedEvents = true
        NSApp.presentationOptions = [.autoHideDock, .autoHideMenuBar]
        topSafeInset = Self.topSafeInset(for: screen)
        let target = screen.frame
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.25
            context.timingFunction = CAMediaTimingFunction(name: .easeOut)
            window.animator().setFrame(target, display: true)
        }
        if window.isVisible { window.makeKeyAndOrderFront(nil) }
    }

    func exit() {
        guard let window else { return }
        topSafeInset = 0
        if usesNativeFullScreen {
            usesNativeFullScreen = false
            window.collectionBehavior = [.fullScreenPrimary]
            window.toggleFullScreen(nil)
            return
        }
        guard let frame = savedFrame else { return }
        let style = savedStyleMask ?? [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView]
        let level = savedLevel ?? .normal
        window.styleMask = style
        window.isMovableByWindowBackground = savedMovable
        window.level = level
        window.hasShadow = true
        NSApp.presentationOptions = savedPresentation ?? []
        window.collectionBehavior = [.fullScreenNone]
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.22
            context.timingFunction = CAMediaTimingFunction(name: .easeOut)
            window.animator().setFrame(frame, display: true)
        }
        savedFrame = nil
        savedStyleMask = nil
        savedLevel = nil
        savedPresentation = nil
    }
}

struct WindowAccessor: NSViewRepresentable {
    let onWindow: (NSWindow) -> Void

    func makeNSView(context: Context) -> NSView {
        let view = NSView()
        DispatchQueue.main.async {
            if let window = view.window { onWindow(window) }
        }
        return view
    }

    func updateNSView(_ nsView: NSView, context: Context) {
        DispatchQueue.main.async {
            if let window = nsView.window { onWindow(window) }
        }
    }
}
