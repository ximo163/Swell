// 在屏幕上同一个位置按固定间隔点鼠标。用法：click <x> <y> <次数> <间隔毫秒>
// 用系统的鼠标事件而不是测试框架：框架每点一下都要把界面元素查一遍，那些开销会算到 App 头上。
import CoreGraphics
import Foundation

let values = CommandLine.arguments.dropFirst().compactMap(Double.init)
guard values.count == 4 else { fatalError("用法：click <x> <y> <次数> <间隔毫秒>") }
let point = CGPoint(x: values[0], y: values[1])
func send(_ type: CGEventType) {
    CGEvent(mouseEventSource: nil, mouseType: type, mouseCursorPosition: point, mouseButton: .left)?.post(tap: .cghidEventTap)
}
send(.mouseMoved)
for _ in 0..<Int(values[2]) {
    send(.leftMouseDown)
    usleep(30_000)
    send(.leftMouseUp)
    usleep(UInt32(values[3] * 1000) - 30_000)
}
