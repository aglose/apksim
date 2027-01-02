import Foundation

extension XCUIApplication {
  // The loader supplies both XCTest and XCUIAutomation from XCTest. Export the latter's Swift
  // entry point here with its public DocC identifier (frameworks/System/XCTest/EVIDENCE.md).
  @_silgen_name("$sSo15XCUIApplicationC14XCUIAutomationE25performAccessibilityAudit3for_ySo017XCUIAccessibilityE4TypeV_SbSo0gE5IssueCKcSgtKF")
  @MainActor @nonobjc @preconcurrency
  public func performAccessibilityAudit(for auditTypes: XCUIAccessibilityAuditType = .all,
                                        _ issueHandler: ((XCUIAccessibilityAuditIssue) throws -> Bool)? = nil) throws {
    guard let issueHandler else {
      try _apxPerformAccessibilityAudit(auditTypes, issueHandler: nil)
      return
    }
    // The Objective-C block cannot throw. Stop calling the user's handler at its first error,
    // and propagate that same error once the synchronous walk has returned.
    var thrown: Error?
    try _apxPerformAccessibilityAudit(auditTypes) { issue in
      if thrown != nil { return true }
      do { return try issueHandler(issue) }
      catch { thrown = error; return true }
    }
    if let thrown { throw thrown }
  }
}
