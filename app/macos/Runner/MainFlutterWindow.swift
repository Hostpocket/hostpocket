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

    // Cheap clipboard-change probe: NSPasteboard.changeCount is an in-process
    // integer read. The host polls THIS instead of spawning `pbpaste` every
    // tick, and only reads the contents when the count moves.
    let pasteboard = FlutterMethodChannel(
      name: "tether/pasteboard",
      binaryMessenger: flutterViewController.engine.binaryMessenger)
    pasteboard.setMethodCallHandler { call, result in
      guard call.method == "changeCount" else {
        result(FlutterMethodNotImplemented)
        return
      }
      result(NSPasteboard.general.changeCount)
    }

    // App catalog for the phone's Dock: installed apps, their icons, what's
    // running, and launching — all in-process via NSWorkspace/FileManager.
    // Replaces `osascript … System Events` (spins up System Events + an
    // AppleScript runtime per call) on the hot polling path.
    let apps = FlutterMethodChannel(
      name: "tether/apps",
      binaryMessenger: flutterViewController.engine.binaryMessenger)
    apps.setMethodCallHandler { call, result in
      let args = call.arguments as? [String: Any] ?? [:]
      switch call.method {
      case "list":
        DispatchQueue.global(qos: .utility).async {
          let list = TetherApps.installed()
          DispatchQueue.main.async { result(list) }
        }
      case "running":
        result(TetherApps.running())
      case "runningNames":
        result(NSWorkspace.shared.runningApplications
          .filter { $0.activationPolicy == .regular }
          .compactMap { $0.localizedName })
      case "icon":
        guard let path = args["path"] as? String else {
          result(nil)
          return
        }
        let size = args["size"] as? Int ?? 96
        DispatchQueue.global(qos: .utility).async {
          let data = TetherApps.iconPNG(path: path, px: size)
          DispatchQueue.main.async {
            result(data.map { FlutterStandardTypedData(bytes: $0) })
          }
        }
      case "open":
        guard let path = args["path"] as? String else {
          result(false)
          return
        }
        let url = URL(fileURLWithPath: path)
        let cfg = NSWorkspace.OpenConfiguration()
        cfg.activates = true
        NSWorkspace.shared.openApplication(at: url, configuration: cfg) { app, err in
          DispatchQueue.main.async { result(err == nil) }
        }
      case "quit":
        guard let path = args["path"] as? String else {
          result(false)
          return
        }
        let force = args["force"] as? Bool ?? false
        var any = false
        for app in NSWorkspace.shared.runningApplications
        where app.bundleURL?.path == path {
          any = (force ? app.forceTerminate() : app.terminate()) || any
        }
        result(any)
      default:
        result(FlutterMethodNotImplemented)
      }
    }

    super.awakeFromNib()
  }
}

/// NSWorkspace-backed app catalog (see the "tether/apps" channel).
enum TetherApps {
  static func installed() -> [[String: Any]] {
    let fm = FileManager.default
    var roots = [
      "/Applications",
      "/System/Applications",
      "/System/Applications/Utilities",
      "/Applications/Utilities",
    ]
    roots.append((NSHomeDirectory() as NSString).appendingPathComponent("Applications"))
    var seen = Set<String>()
    var out: [[String: Any]] = []
    func add(_ path: String) {
      guard !seen.contains(path) else { return }
      seen.insert(path)
      let bundle = Bundle(path: path)
      if let bg = bundle?.object(forInfoDictionaryKey: "LSUIElement") as? Bool, bg {
        return // agent/menu-bar helpers aren't launchable "apps"
      }
      let name = (bundle?.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String)
        ?? fm.displayName(atPath: path).replacingOccurrences(of: ".app", with: "")
      out.append(["id": path, "name": name, "bundle": bundle?.bundleIdentifier ?? ""])
    }
    for root in roots {
      guard let items = try? fm.contentsOfDirectory(atPath: root) else { continue }
      for item in items {
        let full = (root as NSString).appendingPathComponent(item)
        if item.hasSuffix(".app") {
          add(full)
        } else {
          // One level down: vendor folders like /Applications/Adobe X/*.app
          var isDir: ObjCBool = false
          if fm.fileExists(atPath: full, isDirectory: &isDir), isDir.boolValue,
            let sub = try? fm.contentsOfDirectory(atPath: full)
          {
            for s in sub where s.hasSuffix(".app") {
              add((full as NSString).appendingPathComponent(s))
            }
          }
        }
      }
    }
    // Finder lives in CoreServices, not /Applications.
    add("/System/Library/CoreServices/Finder.app")
    return out.sorted {
      ($0["name"] as! String).localizedCaseInsensitiveCompare($1["name"] as! String)
        == .orderedAscending
    }
  }

  static func running() -> [String] {
    NSWorkspace.shared.runningApplications
      .filter { $0.activationPolicy == .regular }
      .compactMap { $0.bundleURL?.path }
  }

  static func iconPNG(path: String, px: Int) -> Data? {
    let icon = NSWorkspace.shared.icon(forFile: path)
    let size = NSSize(width: px, height: px)
    guard let rep = NSBitmapImageRep(
      bitmapDataPlanes: nil, pixelsWide: px, pixelsHigh: px,
      bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
      colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)
    else { return nil }
    rep.size = size
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    icon.draw(in: NSRect(origin: .zero, size: size), from: .zero,
              operation: .copy, fraction: 1.0)
    NSGraphicsContext.restoreGraphicsState()
    return rep.representation(using: .png, properties: [:])
  }
}
