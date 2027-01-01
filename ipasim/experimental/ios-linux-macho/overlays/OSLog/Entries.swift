@_exported import OSLog
import Foundation

@_silgen_name("apx_gap") private func gap(_ text: UnsafePointer<CChar>)
extension OSLogStore {
  @nonobjc public func getEntries(with options: OSLogEnumeratorOptions = [], at position: OSLogPosition? = nil,
                                  matching predicate: NSPredicate? = nil) throws -> AnySequence<OSLogEntry> {
    gap("OSLog: no unified log store")
    throw CocoaError(.featureUnsupported)
  }
}
