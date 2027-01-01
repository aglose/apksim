// The overlay these come from is older than Sendable. As the documentation has it: values, or objects that threads share.
extension DispatchData: @unchecked Sendable {}
extension DispatchData.Deallocator: @unchecked Sendable {}
extension DispatchDataIterator: @unchecked Sendable {}
extension DispatchPredicate: @unchecked Sendable {}
extension DispatchQoS: @unchecked Sendable {}
extension DispatchQoS.QoSClass: @unchecked Sendable {}
extension DispatchSpecificKey: @unchecked Sendable {}
extension DispatchTime: @unchecked Sendable {}
extension DispatchTimeInterval: @unchecked Sendable {}
extension DispatchWallTime: @unchecked Sendable {}
extension DispatchWorkItemFlags: @unchecked Sendable {}
