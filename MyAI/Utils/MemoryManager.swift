import Foundation

/// 内存管理器 - 监控系统内存压力并释放资源
final class MemoryManager {
    static let shared = MemoryManager()
    
    private var memoryPressureObserver: NSObjectProtocol?
    private var isMonitoring = false
    
    /// 内存压力阈值（百分比）
    private let warningThreshold: Double = 0.8
    private let criticalThreshold: Double = 0.9
    
    /// 内存压力级别
    enum PressureLevel {
        case normal
        case warning
        case critical
    }
    
    /// 当前内存压力级别
    private(set) var currentPressure: PressureLevel = .normal
    
    /// 内存警告回调
    var onMemoryWarning: ((PressureLevel) -> Void)?
    
    private init() {}
    
    /// 开始监控内存压力
    func startMonitoring() {
        guard !isMonitoring else { return }
        isMonitoring = true
        
        // 监听 Darwin 通知中心的内存压力通知
        memoryPressureObserver = NotificationCenter.default.addObserver(
            forName: NSNotification.Name("NSApplicationLowMemory"),
            object: nil,
            queue: .main
        ) { [weak self] _ in
            self?.handleMemoryWarning()
        }
        
        // 定期检查内存使用
        startPeriodicCheck()
        
        print("[MemoryManager] 开始监控内存压力")
    }
    
    /// 停止监控
    func stopMonitoring() {
        isMonitoring = false
        if let observer = memoryPressureObserver {
            NotificationCenter.default.removeObserver(observer)
            memoryPressureObserver = nil
        }
        print("[MemoryManager] 停止监控内存压力")
    }
    
    /// 获取当前内存使用信息
    func getMemoryUsage() -> (used: UInt64, total: UInt64, percentage: Double) {
        var info = mach_task_basic_info()
        var count = mach_msg_type_number_t(MemoryLayout<mach_task_basic_info>.size) / 4
        
        let kerr = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: 1) {
                task_info(mach_task_self_, task_flavor_t(MACH_TASK_BASIC_INFO), $0, &count)
            }
        }
        
        let usedMemory = kerr == KERN_SUCCESS ? info.resident_size : 0
        
        let totalMemory = ProcessInfo.processInfo.physicalMemory
        
        let percentage = Double(usedMemory) / Double(totalMemory) * 100.0
        
        return (usedMemory, totalMemory, percentage)
    }
    
    /// 打印当前内存状态
    func printMemoryStatus() {
        let (used, total, percentage) = getMemoryUsage()
        let usedMB = Double(used) / 1024.0 / 1024.0
        let totalMB = Double(total) / 1024.0 / 1024.0
        print("[MemoryManager] 内存使用：\(String(format: "%.1f", usedMB))MB / \(String(format: "%.1f", totalMB))MB (\(String(format: "%.1f", percentage))%)")
    }
    
    // MARK: - Private
    
    private func handleMemoryWarning() {
        print("[MemoryManager] ⚠️ 收到系统内存警告")
        currentPressure = .warning
        onMemoryWarning?(.warning)
    }
    
    private func startPeriodicCheck() {
        // 每 30 秒检查一次内存使用
        let interval: TimeInterval = 30.0
        DispatchQueue.global(qos: .background).asyncAfter(deadline: .now() + interval) { [weak self] in
            self?.checkMemoryLevel()
            self?.startPeriodicCheck()
        }
    }
    
    private func checkMemoryLevel() {
        let (_, _, percentage) = getMemoryUsage()
        let oldPressure = currentPressure
        
        if percentage >= criticalThreshold * 100 {
            currentPressure = .critical
        } else if percentage >= warningThreshold * 100 {
            currentPressure = .warning
        } else {
            currentPressure = .normal
        }
        
        // 压力级别变化时通知
        if currentPressure != oldPressure && currentPressure != .normal {
            print("[MemoryManager] ⚠️ 内存压力升级：\(currentPressure)")
            DispatchQueue.main.async { [weak self] in
                self?.onMemoryWarning?(self?.currentPressure ?? .normal)
            }
        }
    }
    
    /// 释放缓存资源
    func releaseCachedResources() {
        print("[MemoryManager] 释放缓存资源...")
        
        // 通知各组件释放缓存
        onMemoryWarning?(.warning)
        
        // 强制垃圾回收（在极端情况下使用）
        if currentPressure == .critical {
            print("[MemoryManager] ⚠️ 临界内存压力，建议重启应用")
        }
    }
}
