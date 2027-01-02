import Foundation

func checkFiles() throws {
  let fm = FileManager.default, folder = fm.temporaryDirectory.appendingPathComponent("check-\(UUID().uuidString)")
  try fm.createDirectory(at: folder, withIntermediateDirectories: true); defer { try? fm.removeItem(at: folder) }
  let file = folder.appendingPathComponent("a.txt"); try "Grüße".write(to: file, atomically: true, encoding: .utf8)
  expect(try String(contentsOf: file, encoding: .utf8), "Grüße"); expect(try Data(contentsOf: file).count, 7); expect(try String(contentsOf: file), "Grüße")
  try Data([1, 2]).write(to: folder.appendingPathComponent("b"), options: .atomic); expect(try fm.contentsOfDirectory(atPath: folder.path).sorted(), ["a.txt", "b"])
  expect(try fm.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil).count, 2)
  expect((thrown { try Data().write(to: file, options: .withoutOverwriting) } as? CocoaError)?.code, .fileWriteFileExists); let values = try file.resourceValues(forKeys: [.fileSizeKey, .isDirectoryKey, .nameKey, .contentModificationDateKey])
  expect(values.fileSize, 7); expect(values.isDirectory, false); expect(values.name, "a.txt"); expect(abs(values.contentModificationDate!.timeIntervalSinceNow) < 100)
  let attributes = try fm.attributesOfItem(atPath: file.path); expect(attributes[.size] as? Int, 7)
  expect(attributes[.type] as? FileAttributeType, .typeRegular); try fm.moveItem(at: file, to: folder.appendingPathComponent("c"))
  expect(fm.fileExists(atPath: file.path), false); expect(try folder.checkResourceIsReachable())
  try fm.copyItem(at: folder.appendingPathComponent("c"), to: file); var found: [String] = []; for case let u as URL in fm.enumerator(at: folder, includingPropertiesForKeys: nil)! { found.append(u.lastPathComponent) }; expect(found.sorted(), ["a.txt", "b", "c"])
  let handle = try FileHandle(forUpdating: file)
  expect(try handle.read(upToCount: 2), Data("Gr".utf8)); try handle.seekToEnd(); try handle.write(contentsOf: Data("!".utf8)); try handle.seek(toOffset: 7)
  expect(try handle.readToEnd(), Data("!".utf8)); expect(try handle.offset(), 8); try handle.close()
  expect(fm.urls(for: .documentDirectory, in: .userDomainMask).first?.lastPathComponent, "Documents")
  expect(try fm.url(for: .cachesDirectory, in: .userDomainMask, appropriateFor: nil, create: true).lastPathComponent, "Caches")
  expect(try file.bookmarkData().isEmpty, false)
  expect(ProcessInfo.processInfo.arguments.count > 0)
  expect(ProcessInfo.processInfo.isOperatingSystemAtLeast(OperatingSystemVersion(majorVersion: 15, minorVersion: 0, patchVersion: 0)))
  expect(ProcessInfo.processInfo.operatingSystemVersion.majorVersion >= 15); expect(Bundle.main.bundleIdentifier, "dev.apksim.checkswiftfoundation")
  expect(Bundle.main.object(forInfoDictionaryKey: "CFBundleName") as? String, "Foundation in Swift")
}
