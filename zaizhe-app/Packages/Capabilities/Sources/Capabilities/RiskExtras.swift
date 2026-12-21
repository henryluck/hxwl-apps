import CoreTelephony
import Darwin
import Foundation
import MachO
import UIKit

/// 归因风控字段（文档 8.4.1「部分风控指标获取代码参考」的 Swift 移植）。
/// 全部为只读设备检查，无审核风险；开发期调试器/模拟器会如实命中对应指标。
public enum RiskExtras {

    /// 是否越狱（常见越狱路径 + 系统区可写 + DYLD 注入环境变量）
    public static func isJailBroken() -> Bool {
        let paths = ["/Applications/Cydia.app",
                     "/Library/MobileSubstrate/MobileSubstrate.dylib",
                     "/bin/bash", "/usr/sbin/sshd", "/etc/apt",
                     "/private/var/lib/apt/", "/private/var/lib/cydia", "/private/var/stash"]
        if paths.contains(where: { FileManager.default.fileExists(atPath: $0) }) { return true }
        let probe = "/private/jailbreak.txt"
        do {
            try "Jailbreak test".write(toFile: probe, atomically: true, encoding: .utf8)
            try? FileManager.default.removeItem(atPath: probe)   // 删除文件以免留下痕迹（文档口径）
            return true
        } catch {
            // 系统区写不进 → 非越狱
        }
        return getenv("DYLD_INSERT_LIBRARIES") != nil
    }

    /// 是否调试中（sysctl P_TRACED）
    public static func isBeingDebugged() -> Bool {
        var info = kinfo_proc()
        var size = MemoryLayout<kinfo_proc>.stride
        var mib: [Int32] = [CTL_KERN, KERN_PROC, KERN_PROC_PID, getpid()]
        let ret = sysctl(&mib, u_int(mib.count), &info, &size, nil, 0)
        return ret == 0 && (info.kp_proc.p_flag & P_TRACED) != 0
    }

    /// 是否被 Hook（加载了系统目录之外的动态库；文档口径）
    public static func isHooked() -> Bool {
        (0..<_dyld_image_count()).contains { i in
            guard let name = _dyld_get_image_name(i) else { return false }
            return !String(cString: name).hasPrefix("/System")
        }
    }

    /// 是否模拟器
    public static func isRunningInSimulator() -> Bool {
        #if targetEnvironment(simulator)
        true
        #else
        false
        #endif
    }

    /// 是否安装微信（需 Info.plist LSApplicationQueriesSchemes 含 weixin）
    public static func isInstalledWeChat() -> Bool {
        guard let url = URL(string: "weixin://") else { return false }
        return UIApplication.shared.canOpenURL(url)
    }

    /// 是否连接 VPN（utun 网卡）
    public static func isVPN() -> Bool {
        var ifaddr: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&ifaddr) == 0, let first = ifaddr else { return false }
        defer { freeifaddrs(ifaddr) }
        var cursor: UnsafeMutablePointer<ifaddrs>? = first
        while let p = cursor {
            let saFamily = p.pointee.ifa_addr.pointee.sa_family
            if let namePtr = p.pointee.ifa_name,
               let name = String(validatingUTF8: namePtr),
               name.hasPrefix("utun"), saFamily == UInt8(AF_INET) {
                return true
            }
            cursor = p.pointee.ifa_next
        }
        return false
    }

    /// SIM 卡是否就绪（有活跃无线电接入技术）
    public static func isSimCardReady() -> Bool {
        let info = CTTelephonyNetworkInfo()
        return info.serviceCurrentRadioAccessTechnology?.isEmpty == false
    }

    /// riskExtras 嵌套字典（文档 8.4.1 五项）
    public static func collect() -> [String: Any] {
        ["isJailBroken": isJailBroken(), "isBeingDebug": isBeingDebugged(),
         "isHooked": isHooked(), "isRunningInSimulator": isRunningInSimulator(),
         "isInstalledWeChat": isInstalledWeChat()]
    }
}
