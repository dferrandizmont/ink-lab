import Flutter
import UIKit
import XCTest
@testable import Runner

class RunnerTests: XCTestCase {

  func testPageTryBackupExclusionIgnoresCallerPath() throws {
    let fileManager = FileManager.default
    let root = fileManager.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    let draft = root.appendingPathComponent("page_try", isDirectory: true)
    var other = root.appendingPathComponent("other", isDirectory: true)
    try fileManager.createDirectory(at: draft, withIntermediateDirectories: true)
    defer { try? fileManager.removeItem(at: root) }
    try fileManager.createDirectory(at: other, withIntermediateDirectories: false)
    var included = URLResourceValues()
    included.isExcludedFromBackup = false
    try other.setResourceValues(included)

    let call = FlutterMethodCall(methodName: "excludeFromBackup", arguments: other.path)
    AppDelegate.handlePageTryDraftBackup(call, supportDirectory: { root }) { value in
      XCTAssertNil(value)
    }
    let callerDirectory = URL(fileURLWithPath: other.path, isDirectory: true)
    XCTAssertEqual(
      try draft.resourceValues(forKeys: [.isExcludedFromBackupKey]).isExcludedFromBackup, true)
    XCTAssertNotEqual(
      try callerDirectory.resourceValues(forKeys: [.isExcludedFromBackupKey]).isExcludedFromBackup, true)
  }

}
