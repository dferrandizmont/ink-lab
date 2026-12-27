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

  func testWindowControlsAddOnlyTheMissingTopInset() {
    XCTAssertEqual(WindowControlsViewController.extraTopInset(plain: 32, clearOfControls: 32), 0)
    XCTAssertEqual(WindowControlsViewController.extraTopInset(plain: 0, clearOfControls: 44), 44)
    XCTAssertEqual(WindowControlsViewController.extraTopInset(plain: 32, clearOfControls: 0), 0)
  }

  func testMainStoryboardStartsWithTheWindowControlsController() {
    let storyboard = UIStoryboard(name: "Main", bundle: Bundle(for: AppDelegate.self))
    XCTAssertTrue(storyboard.instantiateInitialViewController() is WindowControlsViewController)
  }

  func testDamagedPreferencesAreRenamedWithTheirBytes() throws {
    try withPreferencesFolder { folder in
      let file = folder.appendingPathComponent("app.test.plist")
      let healthy = try PropertyListSerialization.data(
        fromPropertyList: Dictionary(uniqueKeysWithValues: (0..<80).map { ("key\($0)", "value\($0)") }),
        format: .binary, options: 0)
      for bytes in [healthy.prefix(healthy.count / 2), Data([0, 255]) + Data("not a plist <<<".utf8)] {
        try Data(bytes).write(to: file)
        let copy = DamagedPreferences.setAside(
          bundleId: "app.test", folder: folder, now: Date(timeIntervalSince1970: 12.5))
        XCTAssertEqual(copy?.lastPathComponent, "app.test.plist.damaged-12500")
        XCTAssertFalse(FileManager.default.fileExists(atPath: file.path))
        XCTAssertEqual(try Data(contentsOf: XCTUnwrap(copy)), Data(bytes))
        try FileManager.default.removeItem(at: XCTUnwrap(copy))
      }
    }
  }

  func testHealthyEmptyOrMissingPreferencesAreNotTouched() throws {
    try withPreferencesFolder { folder in
      XCTAssertNil(DamagedPreferences.setAside(bundleId: "app.test", folder: folder))
      let file = folder.appendingPathComponent("app.test.plist")
      let healthy: [Data] = [
        Data(),
        try PropertyListSerialization.data(fromPropertyList: [String: String](), format: .binary, options: 0),
        try PropertyListSerialization.data(fromPropertyList: ["other": 1], format: .binary, options: 0),
        try PropertyListSerialization.data(fromPropertyList: ["other": 1], format: .xml, options: 0),
      ]
      for bytes in healthy {
        try bytes.write(to: file)
        XCTAssertNil(DamagedPreferences.setAside(bundleId: "app.test", folder: folder))
        XCTAssertEqual(try Data(contentsOf: file), bytes)
      }
      XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: folder.path), ["app.test.plist"])
    }
  }

  private func withPreferencesFolder(_ body: (URL) throws -> Void) throws {
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: folder) }
    try body(folder)
  }

}
