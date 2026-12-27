import Flutter
import UIKit

class SceneDelegate: FlutterSceneDelegate {

}

/// Keeps the app's content below the iPadOS window controls.
///
/// From iPadOS 26, an app in a window has its close, minimise and full screen buttons drawn over its top leading
/// corner, and the plain safe area does not count them: they sat on top of the Back button. This adds the missing
/// height to the safe area, which Flutter already reads as `MediaQuery.padding`, so no Dart code has to know.
class WindowControlsViewController: FlutterViewController {
  private var sensor: WindowControlsSensor?

  override func viewDidLayoutSubviews() {
    super.viewDidLayoutSubviews()
    installSensor()
    updateWindowControlsInset()
  }

  override func viewSafeAreaInsetsDidChange() {
    super.viewSafeAreaInsetsDidChange()
    updateWindowControlsInset()
  }

  /// Leaving or entering a window can move the controls after this view's last layout, and nothing else reports it: a
  /// view pinned to the area clear of controls changes size when they do.
  private func installSensor() {
    guard #available(iOS 26.0, *), traitCollection.userInterfaceIdiom == .pad, let window = view.window,
      sensor?.superview !== window
    else { return }
    sensor?.removeFromSuperview()
    let sensor = WindowControlsSensor()
    sensor.isHidden = true
    sensor.isUserInteractionEnabled = false
    sensor.translatesAutoresizingMaskIntoConstraints = false
    sensor.onChange = { [weak self] in self?.updateWindowControlsInset() }
    window.insertSubview(sensor, at: 0)
    let clear = window.layoutGuide(for: .safeArea(cornerAdaptation: .vertical))
    NSLayoutConstraint.activate([
      sensor.topAnchor.constraint(equalTo: window.topAnchor),
      sensor.bottomAnchor.constraint(equalTo: clear.topAnchor),
      sensor.leadingAnchor.constraint(equalTo: window.leadingAnchor),
      sensor.widthAnchor.constraint(equalToConstant: 1),
    ])
    self.sensor = sensor
  }

  private func updateWindowControlsInset() {
    guard #available(iOS 26.0, *), traitCollection.userInterfaceIdiom == .pad, let window = view.window else { return }
    // Measured on the window: this controller's own view already includes the extra inset.
    let extra = Self.extraTopInset(
      plain: window.safeAreaInsets.top,
      clearOfControls: window.edgeInsets(for: .safeArea(cornerAdaptation: .vertical)).top)
    if abs(additionalSafeAreaInsets.top - extra) > 0.5 {
      additionalSafeAreaInsets.top = extra
    }
  }

  static func extraTopInset(plain: CGFloat, clearOfControls: CGFloat) -> CGFloat {
    max(0, clearOfControls - plain)
  }
}

private class WindowControlsSensor: UIView {
  var onChange: (() -> Void)?

  override func layoutSubviews() {
    super.layoutSubviews()
    onChange?()
  }
}
