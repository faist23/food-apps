import Foundation
import OSLog
import SwiftData

private let persistenceLog = Logger(subsystem: "com.ridepro.biteledger", category: "persistence")

extension ModelContext {
    /// Saves, and logs any failure (with the call site) instead of discarding it.
    ///
    /// Replaces `try? context.save()`, which hid every save error. Failures are logged at
    /// error level under subsystem `com.ridepro.biteledger`, category `persistence`
    /// (visible in Console.app / `log stream`). Returns whether the save succeeded.
    @discardableResult
    public func saveOrLog(file: StaticString = #fileID, line: UInt = #line) -> Bool {
        do {
            try save()
            return true
        } catch {
            persistenceLog.error("save failed at \(file, privacy: .public):\(line, privacy: .public): \(String(describing: error), privacy: .public)")
            return false
        }
    }
}
