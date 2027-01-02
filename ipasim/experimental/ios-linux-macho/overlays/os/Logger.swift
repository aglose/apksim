@_exported import os
import os.log
import ObjectiveC

/// A subsystem's log for one category; the text and the values of a message are put together by whoever reads the log. Not frozen:
/// apps ask for its size and go through its functions.
public struct Logger: @unchecked Sendable {
  public let logObject: OSLog

  public init(subsystem: String, category: String) { logObject = OSLog(subsystem: subsystem, category: category) }
  public init() { logObject = .default }
  public init(_ logObj: OSLog) { logObject = logObj }
}

// The compiler folds a message into its format string and the code that writes its arguments (the "oslog" semantics), so that only
// the call of _os_log_impl is left in the program that logs.
@_semantics("oslog.log_with_level")
@_transparent @_optimize(none)
public func osLog(log logObject: OSLog, level: OSLogType, _ message: OSLogMessage) {
  let formatString = message.interpolation.formatString
  let preamble = message.interpolation.preamble
  let argumentCount = message.interpolation.argumentCount
  let bufferSize = message.bufferSize
  let objectCount = message.interpolation.objectArgumentCount
  let stringCount = message.interpolation.stringArgumentCount
  let uint32bufferSize = UInt32(bufferSize)
  let argumentClosures = message.interpolation.arguments.argumentClosures
  let formatStringPointer = _getGlobalStringTablePointer(formatString)

  guard logObject.isEnabled(type: level) else { return }

  let bufferMemory = UnsafeMutablePointer<UInt8>.allocate(capacity: bufferSize)
  let objectArguments = createStorage(capacity: objectCount, type: NSObject.self)
  let stringArgumentOwners = createStorage(capacity: stringCount, type: Any.self)
  var currentBufferPosition = bufferMemory
  var objectArgumentsPosition = objectArguments
  var stringArgumentOwnersPosition = stringArgumentOwners
  serialize(preamble, at: &currentBufferPosition)
  serialize(argumentCount, at: &currentBufferPosition)
  argumentClosures.forEach { $0(&currentBufferPosition, &objectArgumentsPosition, &stringArgumentOwnersPosition) }

  ___os_log_impl(
    UnsafeMutableRawPointer(mutating: #dsohandle), logObject, level, formatStringPointer, bufferMemory, uint32bufferSize)

  destroyStorage(objectArguments, count: objectCount)
  destroyStorage(stringArgumentOwners, count: stringCount)
  bufferMemory.deallocate()
}

extension Logger {
  @_semantics("oslog.requires_constant_arguments") @_transparent
  public func log(_ message: OSLogMessage) { osLog(log: logObject, level: .default, message) }
  @_semantics("oslog.log_with_level") @_transparent
  public func log(level: OSLogType, _ message: OSLogMessage) { osLog(log: logObject, level: level, message) }
  @_semantics("oslog.requires_constant_arguments") @_transparent
  public func trace(_ message: OSLogMessage) { osLog(log: logObject, level: .debug, message) }
  @_semantics("oslog.requires_constant_arguments") @_transparent
  public func debug(_ message: OSLogMessage) { osLog(log: logObject, level: .debug, message) }
  @_semantics("oslog.requires_constant_arguments") @_transparent
  public func info(_ message: OSLogMessage) { osLog(log: logObject, level: .info, message) }
  @_semantics("oslog.requires_constant_arguments") @_transparent
  public func notice(_ message: OSLogMessage) { osLog(log: logObject, level: .default, message) }
  @_semantics("oslog.requires_constant_arguments") @_transparent
  public func warning(_ message: OSLogMessage) { osLog(log: logObject, level: .error, message) }
  @_semantics("oslog.requires_constant_arguments") @_transparent
  public func error(_ message: OSLogMessage) { osLog(log: logObject, level: .error, message) }
  @_semantics("oslog.requires_constant_arguments") @_transparent
  public func critical(_ message: OSLogMessage) { osLog(log: logObject, level: .fault, message) }
  @_semantics("oslog.requires_constant_arguments") @_transparent
  public func fault(_ message: OSLogMessage) { osLog(log: logObject, level: .fault, message) }
}
