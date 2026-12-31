import Foundation

/// 在服务器上运行的探针。不安装任何东西：一段 sh 脚本，收到一行就报一次数，输入关闭就退出。
enum HealthProbe {
    /// 脚本里不能出现单引号，因为整段要放进单引号里交给对方的登录 shell。
    static let script = """
        os=$(uname -s)
        while read -r x; do
        echo @pong
        case $os in
        Linux)
        echo @cpu; head -n 1 /proc/stat
        echo @mem; cat /proc/meminfo
        echo @load; cat /proc/loadavg
        echo @uptime; cat /proc/uptime
        echo @net; cat /proc/net/dev
        echo @cores; grep -c ^processor /proc/cpuinfo
        ;;
        Darwin)
        echo @pscpu; ps -A -o %cpu
        echo @memsize; sysctl -n hw.memsize
        echo @vmstat; vm_stat
        echo @load; sysctl -n vm.loadavg
        echo @boot; sysctl -n kern.boottime; date +%s
        echo @cores; sysctl -n hw.ncpu
        ;;
        *) echo @unsupported; echo $os ;;
        esac
        echo @disk; df -kP / 2>/dev/null | tail -n 1
        echo @end
        done
        """

    static var command: String { "exec sh -c '\(script)'" }
}

/// 一次采样的原始内容：段名 → 行。
struct HealthFrame {
    var sections: [String: [String]] = [:]
    /// 收到完整一帧的时刻（秒，单调时钟）。
    var time: Double = 0

    func first(_ name: String) -> String? { sections[name]?.first }
}

/// 把探针输出的字节流切成帧。
struct HealthFrameParser {
    private var pending = Data()
    private var frame: HealthFrame?
    private var section = ""

    enum Event { case pong, frame(HealthFrame) }

    mutating func feed(_ data: Data) -> [Event] {
        pending.append(data)
        var events: [Event] = []
        while let end = pending.firstIndex(of: 0x0A) {
            let line = String(decoding: pending[pending.startIndex..<end], as: UTF8.self)
            pending = Data(pending[pending.index(after: end)...])
            switch line {
            case "@pong":
                frame = HealthFrame()
                section = ""
                events.append(.pong)
            case "@end":
                if let frame { events.append(.frame(frame)) }
                frame = nil
            case _ where line.hasPrefix("@"):
                section = String(line.dropFirst())
                frame?.sections[section] = []
            default:
                frame?.sections[section]?.append(line)
            }
        }
        return events
    }
}

public struct HealthSample: Equatable, Sendable {
    /// 0...1。第一次采样时没有上一次可比，为 nil。
    public var cpu: Double?
    public var memoryUsed: Int64?
    public var memoryTotal: Int64?
    public var diskUsed: Int64?
    public var diskTotal: Int64?
    public var load: Double?
    public var cores: Int?
    /// 开机时长，秒。
    public var uptime: Double?
    /// 字节每秒。
    public var received: Double?
    public var sent: Double?
    /// 往返时间，秒。
    public var latency: Double?

    public var memory: Double? { Self.ratio(memoryUsed, memoryTotal) }
    public var disk: Double? { Self.ratio(diskUsed, diskTotal) }

    private static func ratio(_ used: Int64?, _ total: Int64?) -> Double? {
        guard let used, let total, total > 0 else { return nil }
        return min(max(Double(used) / Double(total), 0), 1)
    }

    init() {}

    init(_ frame: HealthFrame, previous: HealthFrame?) {
        cores = frame.first("cores").flatMap { Int($0.trimmed) }
        load = frame.first("load").flatMap { line in
            line.split(whereSeparator: { " {}".contains($0) }).first.flatMap { Double($0) }
        }

        // Linux：两次累计值之差才是这段时间的占用。
        if let now = Self.jiffies(frame), let before = previous.flatMap(Self.jiffies), now.total > before.total {
            cpu = min(max(1 - Double(now.idle - before.idle) / Double(now.total - before.total), 0), 1)
        }
        if let lines = frame.sections["mem"] {
            var values: [Substring: Int64] = [:]
            for line in lines {
                let words = line.split(whereSeparator: { $0 == " " || $0 == ":" })
                if words.count >= 2, let kilobytes = Int64(words[1]) { values[words[0]] = kilobytes * 1024 }
            }
            // MemAvailable 从 Linux 3.14 起才有，更老的内核用近似值。
            let available = values["MemAvailable"]
                ?? values["MemFree"].map { $0 + (values["Buffers"] ?? 0) + (values["Cached"] ?? 0) }
            if let total = values["MemTotal"], let available {
                memoryTotal = total
                memoryUsed = total - available
            }
        }
        if let line = frame.first("uptime") { uptime = line.split(separator: " ").first.flatMap { Double($0) } }
        if let previous, frame.time > previous.time, let now = Self.traffic(frame), let before = Self.traffic(previous),
            now.received >= before.received, now.sent >= before.sent {
            let seconds = frame.time - previous.time
            received = Double(now.received - before.received) / seconds
            sent = Double(now.sent - before.sent) / seconds
        }

        // macOS
        if let lines = frame.sections["pscpu"], let cores, cores > 0 {
            let total = lines.compactMap { Double($0.trimmed) }.reduce(0, +)
            cpu = min(total / 100 / Double(cores), 1)
        }
        if let total = frame.first("memsize").flatMap({ Int64($0.trimmed) }), let lines = frame.sections["vmstat"] {
            let page = lines.first?.firstMatch(of: /page size of (\d+)/).flatMap { Int64($0.1) } ?? 4096
            func pages(_ name: String) -> Int64 {
                lines.first { $0.hasPrefix(name) }?.split(separator: " ").last
                    .flatMap { Int64($0.trimmingCharacters(in: CharacterSet(charactersIn: "."))) } ?? 0
            }
            // 和“活动监视器”的“已使用内存”口径接近：应用内存 + 联动内存 + 被压缩。
            let used = pages("Anonymous pages") + pages("Pages wired down") + pages("Pages occupied by compressor")
            memoryTotal = total
            memoryUsed = min(used * page, total)
        }
        if let lines = frame.sections["boot"], lines.count == 2,
            let boot = lines[0].firstMatch(of: /sec = (\d+)/).flatMap({ Double($0.1) }), let now = Double(lines[1].trimmed) {
            uptime = now - boot
        }

        // df -P：文件系统 总量 已用 可用 百分比 挂载点。总量按“已用+可用”算，和 df 自己的百分比一致。
        if let words = frame.first("disk")?.split(separator: " "), words.count >= 6,
            let used = Int64(words[words.count - 4]), let free = Int64(words[words.count - 3]) {
            diskUsed = used * 1024
            diskTotal = (used + free) * 1024
        }
    }

    private static func jiffies(_ frame: HealthFrame) -> (total: Int64, idle: Int64)? {
        guard let line = frame.first("cpu"), line.hasPrefix("cpu ") else { return nil }
        // user nice system idle iowait irq softirq steal；后面的 guest 已经算在 user 里。
        let values = line.split(separator: " ").dropFirst().prefix(8).compactMap { Int64($0) }
        guard values.count >= 4 else { return nil }
        return (values.reduce(0, +), values[3] + (values.count > 4 ? values[4] : 0))
    }

    private static func traffic(_ frame: HealthFrame) -> (received: Int64, sent: Int64)? {
        guard let lines = frame.sections["net"] else { return nil }
        var received: Int64 = 0
        var sent: Int64 = 0
        for line in lines {
            let parts = line.split(separator: ":", maxSplits: 1)
            guard parts.count == 2 else { continue }
            let name = parts[0].trimmingCharacters(in: .whitespaces)
            // 只算物理出口，容器的虚拟网卡会把同一份流量重复计。
            guard name != "lo", !["veth", "docker", "br-", "virbr", "cni", "flannel"].contains(where: name.hasPrefix) else { continue }
            let values = parts[1].split(separator: " ").compactMap { Int64($0) }
            guard values.count >= 9 else { continue }
            received += values[0]
            sent += values[8]
        }
        return (received, sent)
    }
}

extension StringProtocol {
    var trimmed: String { trimmingCharacters(in: .whitespacesAndNewlines) }
}

// MARK: - 判断

public enum HealthLevel: Int, Comparable, Sendable {
    case calm, busy, strained
    public static func < (a: HealthLevel, b: HealthLevel) -> Bool { a.rawValue < b.rawValue }
}

public enum HealthMetric: Sendable, CaseIterable { case cpu, memory, disk }

extension HealthSample {
    /// 各项的占用和级别。磁盘和内存满了比 CPU 忙更要命，所以阈值不同。
    public func level(of metric: HealthMetric) -> HealthLevel? {
        let (value, busy, strained): (Double?, Double, Double) =
            switch metric {
            case .cpu: (cpu, 0.70, 0.90)
            case .memory: (memory, 0.80, 0.92)
            case .disk: (disk, 0.85, 0.95)
            }
        guard let value else { return nil }
        return value >= strained ? .strained : value >= busy ? .busy : .calm
    }

    public var level: HealthLevel { HealthMetric.allCases.compactMap(level(of:)).max() ?? .calm }

    /// 最需要注意的一项；都平稳时为 nil。
    public var concern: HealthMetric? {
        let worst = level
        guard worst > .calm else { return nil }
        // 同级时先说磁盘和内存：它们不会自己恢复。
        return [.disk, .memory, .cpu].first { level(of: $0) == worst }
    }
}
