import Cocoa
import FlutterMacOS
import macos_window_utils

class MainFlutterWindow: NSWindow {
  override func awakeFromNib() {
    let flutterViewController = FlutterViewController()
    let windowFrame = self.frame
    self.contentViewController = flutterViewController
    self.setFrame(windowFrame, display: true)

    // Transparency-capable surface for the onboarding floating-icon overlay:
    // the Flutter layer must be non-opaque or a clear NSWindow still shows an
    // opaque black sheet. Normal UI is unaffected (scaffolds paint their own
    // background); true transparency turns on only when Dart clears the
    // window background via macos_window_utils.
    flutterViewController.backgroundColor = .clear
    self.isOpaque = false

    // macos_window_utils hook: lets Dart turn the whole window (NSWindow +
    // Flutter view) genuinely transparent for the permission-onboarding
    // floating icon. window_manager alone can't — the Flutter view stays
    // opaque black without this.
    MainFlutterWindowManipulator.start(mainFlutterWindow: self)

    RegisterGeneratedPlugins(registry: flutterViewController)

    // Native display geometry for multi-monitor input mapping. CGDisplayBounds
    // is in the GLOBAL top-left-origin coordinate space — the same space
    // CGEvent injection (enigo) uses, so origins can be passed straight
    // through to the input shim. Flutter's PlatformDispatcher cannot provide
    // per-display origins, hence this channel.
    let displays = FlutterMethodChannel(
      name: "tether/displays",
      binaryMessenger: flutterViewController.engine.binaryMessenger)
    displays.setMethodCallHandler { call, result in
      guard call.method == "bounds" else {
        result(FlutterMethodNotImplemented)
        return
      }
      var count: UInt32 = 0
      CGGetActiveDisplayList(0, nil, &count)
      var ids = [CGDirectDisplayID](repeating: 0, count: Int(count))
      CGGetActiveDisplayList(count, &ids, &count)
      let main = CGMainDisplayID()
      let list: [[String: Any]] = ids.map { id in
        let b = CGDisplayBounds(id)
        return [
          "id": Int(id),
          "x": Int(b.origin.x),
          "y": Int(b.origin.y),
          "w": Int(b.size.width),
          "h": Int(b.size.height),
          "primary": id == main,
        ]
      }
      result(list)
    }

    super.awakeFromNib()
  }
}
