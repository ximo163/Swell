// 打印一个进程到现在为止写了多少字节、被唤醒多少次。用法：usage <进程号>
import Darwin

guard let pid = CommandLine.arguments.dropFirst().first.flatMap(Int32.init) else { fatalError("用法：usage <进程号>") }
var info = rusage_info_v4()
let status = withUnsafeMutablePointer(to: &info) {
    $0.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) { proc_pid_rusage(pid, RUSAGE_INFO_V4, $0) }
}
guard status == 0 else { fatalError("读不到进程 \(pid)") }
print(info.ri_logical_writes, info.ri_pkg_idle_wkups + info.ri_interrupt_wkups)
