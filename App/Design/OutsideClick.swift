import AppKit
import SwiftUI

/// 垫在面板下面，点到面板以外就通知。那一下点击照常传下去：点终端就是点终端，不会被吃掉。
struct OutsideClick: NSViewRepresentable {
    let action: () -> Void

    func makeNSView(context: Context) -> Watcher { Watcher() }
    func updateNSView(_ view: Watcher, context: Context) { view.action = action }

    /// 打开面板的那几个按钮。点它们本来就会开关面板，不能先被当成“点了外面”关掉，又被按钮打开。
    struct Spared: NSViewRepresentable {
        func makeNSView(context: Context) -> NSView {
            let view = Passive()
            Watcher.spared.add(view)
            return view
        }
        func updateNSView(_ view: NSView, context: Context) {}
    }

    /// 只用来量位置，自己不接点击。
    class Passive: NSView {
        override func hitTest(_ point: NSPoint) -> NSView? { nil }

        func contains(_ event: NSEvent) -> Bool {
            event.window === window && bounds.contains(convert(event.locationInWindow, from: nil))
        }
    }

    final class Watcher: Passive {
        static let spared = NSHashTable<Passive>.weakObjects()
        var action: () -> Void = {}
        private var monitor: Any?

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if let monitor { NSEvent.removeMonitor(monitor) }
            monitor = nil
            guard window != nil else { return }
            monitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] event in
                if let self, event.window === self.window, !self.contains(event), !Self.spared.allObjects.contains(where: { $0.contains(event) }) {
                    self.action()
                }
                return event
            }
        }
    }
}
