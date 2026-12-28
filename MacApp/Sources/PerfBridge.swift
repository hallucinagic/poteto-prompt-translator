import Foundation

/// stdout JSON timing contract shared with the XCTest bridge.
enum PerfBridge {
    static func emit(_ label: String, elapsedMs: Double, detail: String? = nil) {
        let ev = PerfEvent(label: label, elapsedMs: elapsedMs, detail: detail)
        if let data = try? JSONEncoder().encode(ev), let line = String(data: data, encoding: .utf8) {
            print("POTETO_PERF_JSON \(line)")
        }
    }

    static func measure<T>(_ label: String, detail: String? = nil, _ block: () throws -> T) rethrows -> T {
        let start = Date()
        let value = try block()
        emit(label, elapsedMs: Date().timeIntervalSince(start) * 1000, detail: detail)
        return value
    }
}
