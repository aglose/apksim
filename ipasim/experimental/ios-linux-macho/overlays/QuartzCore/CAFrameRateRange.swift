@_exported import QuartzCore

extension CAFrameRateRange {
  /// Without a preferred rate the system chooses one of the range.
  public init(minimum: Float, maximum: Float, preferred: Float? = nil) {
    self = __CAFrameRateRangeMake(minimum, maximum, preferred ?? 0)
  }
}
