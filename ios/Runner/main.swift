import UIKit

/// Keeps the bytes of a preferences file that iOS could not read.
enum DamagedPreferences {
  /// Renames the file to `<bundle id>.plist.damaged-<milliseconds since 1970>`,
  /// in the same folder. Dart looks for that name to tell the person.
  ///
  /// Touches nothing when the file is missing, empty, a valid property list or
  /// cannot be read right now: a locked device must not hide healthy data.
  @discardableResult
  static func setAside(
    bundleId: String? = Bundle.main.bundleIdentifier,
    folder: URL? = FileManager.default.urls(for: .libraryDirectory, in: .userDomainMask).first?
      .appendingPathComponent("Preferences", isDirectory: true),
    now: Date = Date()
  ) -> URL? {
    guard let bundleId, let folder else { return nil }
    let file = folder.appendingPathComponent("\(bundleId).plist")
    guard let bytes = try? Data(contentsOf: file), !bytes.isEmpty,
      (try? PropertyListSerialization.propertyList(from: bytes, options: [], format: nil)) == nil
    else { return nil }
    let milliseconds = Int64(now.timeIntervalSince1970 * 1000)
    let copy = folder.appendingPathComponent("\(bundleId).plist.damaged-\(milliseconds)")
    do {
      try FileManager.default.moveItem(at: file, to: copy)
      return copy
    } catch {
      return nil
    }
  }
}

// The app opens by hand, because iOS deletes a preferences file it cannot read
// as soon as UIKit starts: before AppDelegate exists, and before Dart.
DamagedPreferences.setAside()
_ = UIApplicationMain(
  CommandLine.argc, CommandLine.unsafeArgv, nil, NSStringFromClass(AppDelegate.self))
