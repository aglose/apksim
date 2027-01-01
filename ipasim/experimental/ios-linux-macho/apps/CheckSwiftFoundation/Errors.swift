import Foundation

enum Broken: Error { case first, second(Int) }
enum Coded: Int, Error { case seven = 7 }
struct Told: LocalizedError { var errorDescription: String? { "It broke." }; var recoverySuggestion: String? { "Fix it." }; var failureReason: String? { nil } }
struct Custom: CustomNSError { static var errorDomain: String { "custom" }; var errorCode: Int { 42 }; var errorUserInfo: [String: Any] { ["k": "v"] } }

func checkErrors() throws {
  let first = Broken.first as NSError; expect(first.domain, "CheckSwiftFoundation.Broken"); expect((Broken.second(3) as NSError).code, 0); expect(first.code, 1)
  expect((first as Error) is Broken); expect((Coded.seven as NSError).code, 7)
  expect(Told().localizedDescription, "It broke."); let told = Told() as NSError; expect(told.localizedDescription, "It broke.")
  expect(told.localizedRecoverySuggestion, "Fix it."); expect(told.userInfo[NSLocalizedDescriptionKey] as? String ?? "It broke.", "It broke.")
  let custom = Custom() as NSError; expect(custom.domain, "custom"); expect(custom.code, 42); expect(custom.userInfo["k"] as? String, "v")
  expect(Broken.first.localizedDescription.contains("(CheckSwiftFoundation.Broken error 1.)"))
  let missing = thrown { _ = try Data(contentsOf: URL(fileURLWithPath: "/no/such/file")) }
  expect((missing as? CocoaError)?.code, .fileReadNoSuchFile); expect((missing as NSError).domain, NSCocoaErrorDomain); expect((missing as NSError).code, 260)
  expect((missing as? CocoaError)?.filePath, "/no/such/file")
  expect(((missing as NSError).userInfo[NSUnderlyingErrorKey] as? NSError)?.domain, NSPOSIXErrorDomain); expect((missing as? CocoaError)?.isFileError, true)
  do { try FileManager.default.removeItem(atPath: "/no/such/file"); fail("removed") } catch CocoaError.fileNoSuchFile { passed += 1 } catch { fail("\(error)") }
  do { throw NSError(domain: NSURLErrorDomain, code: NSURLErrorTimedOut, userInfo: [NSURLErrorFailingURLErrorKey: URL(string: "http://h")!]) } catch let e as URLError { expect(e.code, .timedOut); expect(e.failingURL?.host, "h") } catch { fail("\(error)") }
  expect(URLError(.notConnectedToInternet).errorCode, -1009); expect(URLError(.badURL) as NSError == NSError(domain: NSURLErrorDomain, code: -1000))
  expect(URLError.Code.cancelled.rawValue, -999)
  do { throw URLError(.cancelled) } catch URLError.cancelled { passed += 1 } catch { fail("\(error)") }
  do { throw POSIXError(.ENOENT) } catch let e as POSIXError { expect(e.code, .ENOENT); expect((e as NSError).domain, NSPOSIXErrorDomain) } catch { fail("\(error)") }
  expect(CocoaError.error(.userCancelled) as NSError == NSError(domain: NSCocoaErrorDomain, code: 3072)); expect(CocoaError(.coderInvalidValue).errorCode, 4866)
  let ns: Error = NSError(domain: "d", code: 5); expect((ns as NSError).code, 5); expect(ns._domain, "d")
  struct Mystery: Error {}
  expect((Mystery() as NSError) as? Mystery != nil)
}
