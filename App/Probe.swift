import Foundation

/// 只在测量分支里：关掉某一项，看开销少多少。
let probeVariant = ProcessInfo.processInfo.environment["SWELL_VARIANT"] ?? ""
