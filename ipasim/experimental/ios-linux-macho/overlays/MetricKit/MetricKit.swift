// https://developer.apple.com/documentation/metrickit
// Signposts that carry the app's metrics. Nothing records them (overlays/os/os.m), so what they cost is a call.
import Foundation
@_exported import MetricKit
@_exported import os

public func mxSignpost(_ type: OSSignpostType, dso: UnsafeRawPointer = #dsohandle, log: OSLog, name: StaticString,
                       signpostID: OSSignpostID = .exclusive, _ format: StaticString = "%{public, signpost:metrics}@",
                       _ arguments: [any CVarArg] = [Unmanaged<NSObject>.fromOpaque(_MXSignpostMetricsSnapshot()).takeUnretainedValue()]) {
  os_signpost(type, dso: dso, log: log, name: name, signpostID: signpostID)
}

public func mxSignpostAnimationIntervalBegin(dso: UnsafeRawPointer = #dsohandle, log: OSLog, name: StaticString,
                                             signpostID: OSSignpostID = .exclusive,
                                             _ format: StaticString = "isAnimation=YES \n%{public, signpost:metrics}@",
                                             _ arguments: [any CVarArg] = [Unmanaged<NSObject>.fromOpaque(_MXSignpostMetricsSnapshot()).takeUnretainedValue()]) {
  os_signpost(.begin, dso: dso, log: log, name: name, signpostID: signpostID)
}
