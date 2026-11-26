import ChargeCore
import Foundation

/// 执行只读硬件诊断，输出已确认可用的控制键和当前电池状态。
func probeHardware() {
    do {
        let hardware = try SMCHardware()
        let sample = try hardware.sample()
        print(hardware.capabilities)
        print("Battery: \(sample.percent)%; cable: \(sample.pluggedIn); adapter: \(sample.usingAdapter); charging: \(sample.isCharging)")
    } catch {
        FileHandle.standardError.write(Data("\(error.localizedDescription)\n".utf8))
        exit(1)
    }
}

/// 沿用助手正常运行时的签名约束验证指定客户端进程。
func verifyClient(pid: pid_t) {
    guard let hash = ClientIdentity.expectedHash(), ClientIdentity.matches(pid: pid, cdHash: hash) else {
        FileHandle.standardError.write(Data("Client identity verification failed.\n".utf8))
        exit(1)
    }
    print("Client identity verified.")
}

if CommandLine.arguments.dropFirst() == ["--probe"] {
    probeHardware()
    exit(0)
}
if CommandLine.arguments.count == 3, CommandLine.arguments[1] == "--verify-client",
   let pid = pid_t(CommandLine.arguments[2]), pid > 0 {
    verifyClient(pid: pid)
    exit(0)
}
guard CommandLine.arguments.count == 1, geteuid() == 0, let hash = ClientIdentity.expectedHash() else {
    FileHandle.standardError.write(Data("MagChargeHelper requires its launchd configuration. Use --probe for read-only diagnostics.\n".utf8))
    exit(1)
}

let runningService: ChargeService? = ChargeService(clientHash: hash)
let listener = NSXPCListener(machServiceName: ChargeHelperIdentity.machService)
listener.setConnectionCodeSigningRequirement("identifier \"\(ChargeHelperIdentity.app)\"")
listener.delegate = runningService
runningService?.start()
listener.activate()
dispatchMain()
