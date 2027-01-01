import ApplicationServices
import Cocoa
import CryptoKit
import ScreenCaptureKit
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

    let menuChannel = FlutterMethodChannel(
      name: "hostpocket/menubar",
      binaryMessenger: flutterViewController.engine.binaryMessenger)
    if let delegate = NSApp.delegate as? AppDelegate {
      delegate.menuBar = MenuBar(channel: menuChannel, window: self)
    }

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
      case "activate":
        // Bring a running app forward by name. openApplication with
        // activates is what macOS 14+ honours from a background app
        // (NSRunningApplication.activate is ignored then).
        let name = (args["name"] as? String ?? "").lowercased()
        let apps = NSWorkspace.shared.runningApplications.filter { $0.activationPolicy == .regular }
        guard let app = apps.first(where: { ($0.localizedName ?? "").lowercased() == name })
          ?? apps.first(where: { ($0.localizedName ?? "").lowercased().contains(name) }),
          let url = app.bundleURL
        else { result(false); return }
        let cfg = NSWorkspace.OpenConfiguration()
        cfg.activates = true
        NSWorkspace.shared.openApplication(at: url, configuration: cfg) { _, err in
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

    // Window switcher (phone: "Windows" on a Dock app): list an app's
    // windows, JPEG previews of them, and raise a specific one. On demand
    // only — nothing here runs unless the phone opens the switcher.
    let windows = FlutterMethodChannel(
      name: "tether/windows",
      binaryMessenger: flutterViewController.engine.binaryMessenger)
    windows.setMethodCallHandler { call, result in
      let args = call.arguments as? [String: Any] ?? [:]
      switch call.method {
      case "list":
        guard let path = args["path"] as? String else { result([]); return }
        // Off the main thread: AX calls into a busy app can block.
        DispatchQueue.global(qos: .userInitiated).async {
          let list = TetherWindows.list(appPath: path)
          DispatchQueue.main.async { result(list) }
        }
      case "thumbs":
        let ids = (args["ids"] as? [Int] ?? []).map { CGWindowID($0) }
        let maxW = args["maxW"] as? Int ?? 640
        TetherWindows.thumbs(ids: ids, maxW: maxW) { map in
          DispatchQueue.main.async {
            var out: [String: FlutterStandardTypedData] = [:]
            for (k, v) in map { out[String(k)] = FlutterStandardTypedData(bytes: v) }
            result(out)
          }
        }
      case "front":
        // Front app + whether a text input has focus. Polled ~2x/s by the
        // host only while a phone is watching; one AX read, cheap.
        let app = NSWorkspace.shared.frontmostApplication
        let out: [String: Any] = [
          "bid": app?.bundleIdentifier ?? "",
          "name": app?.localizedName ?? "",
          "path": app?.bundleURL?.path ?? "",
        ]
        DispatchQueue.global(qos: .userInitiated).async {
          var o = out
          o["text"] = FrontFocus.textFocused()
          DispatchQueue.main.async { result(o) }
        }
      case "elements":
        // Slow apps answer slowly: never on the main thread.
        DispatchQueue.global(qos: .userInitiated).async {
          let out = ScreenWords.read()
          DispatchQueue.main.async { result(out) }
        }
      case "idle":
        // Seconds since the last real keyboard/mouse/trackpad event.
        let any = CGEventType(rawValue: ~0)!
        result(CGEventSource.secondsSinceLastEventType(.hidSystemState, eventType: any))
      case "axAct":
        let ref = args["ref"] as? Int ?? 0
        let action = args["action"] as? String ?? "press"
        DispatchQueue.global(qos: .userInitiated).async {
          let out = ScreenWords.act(ref: ref, action: action)
          DispatchQueue.main.async { result(out) }
        }
      case "focus":
        guard let path = args["path"] as? String, let wid = args["wid"] as? Int
        else { result(false); return }
        DispatchQueue.global(qos: .userInitiated).async {
          let raised = TetherWindows.raise(appPath: path, wid: CGWindowID(wid))
          DispatchQueue.main.async {
            // macOS 14+ "cooperative activation" ignores activate() from a
            // background app — the window got raised but stayed BEHIND the
            // frontmost app, so taps looked dead. openApplication with
            // activates=true is the permitted way (same as Dock launching).
            let cfg = NSWorkspace.OpenConfiguration()
            cfg.activates = true
            NSWorkspace.shared.openApplication(
              at: URL(fileURLWithPath: path), configuration: cfg
            ) { _, _ in
              // Re-raise after activation so the CHOSEN window ends on top.
              DispatchQueue.global(qos: .userInitiated).async {
                _ = TetherWindows.raise(appPath: path, wid: CGWindowID(wid))
                DispatchQueue.main.async { result(raised) }
              }
            }
          }
        }
      default:
        result(FlutterMethodNotImplemented)
      }
    }

    // Web Push to the owner's phone (RFC 8030/8291/8292): this Mac signs
    // and encrypts; Apple/Google/Mozilla only carry bytes they can't read.
    let push = FlutterMethodChannel(
      name: "tether/push",
      binaryMessenger: flutterViewController.engine.binaryMessenger)
    push.setMethodCallHandler { call, result in
      let args = call.arguments as? [String: Any] ?? [:]
      guard #available(macOS 11.0, *) else { result(nil); return }
      switch call.method {
      case "vapidKey":
        result(WebPush.publicKeyB64())
      case "send":
        guard let endpoint = args["endpoint"] as? String,
          let p256dh = args["p256dh"] as? String,
          let auth = args["auth"] as? String,
          let payload = args["payload"] as? String
        else { result(-1); return }
        WebPush.send(endpoint: endpoint, p256dh: p256dh, auth: auth, payload: payload) { code in
          DispatchQueue.main.async { result(code) }
        }
      default:
        result(FlutterMethodNotImplemented)
      }
    }

    super.awakeFromNib()
  }
}

@available(macOS 11.0, *)
enum WebPush {
  private static let store = "hostpocket.vapid.v1"

  static func b64u(_ d: Data) -> String {
    d.base64EncodedString().replacingOccurrences(of: "+", with: "-")
      .replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "=", with: "")
  }
  static func unb64u(_ s: String) -> Data? {
    var t = s.replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
    while t.count % 4 != 0 { t += "=" }
    return Data(base64Encoded: t)
  }

  /// This Mac's VAPID key, made once.
  static func key() -> P256.Signing.PrivateKey {
    if let raw = UserDefaults.standard.data(forKey: store),
      let k = try? P256.Signing.PrivateKey(rawRepresentation: raw) { return k }
    let k = P256.Signing.PrivateKey()
    UserDefaults.standard.set(k.rawRepresentation, forKey: store)
    return k
  }
  static func publicKeyB64() -> String { b64u(key().publicKey.x963Representation) }

  /// Only the real push services: never POST to an address a page picked.
  static func allowed(_ u: URL) -> Bool {
    guard u.scheme == "https", let h = u.host?.lowercased() else { return false }
    return h == "web.push.apple.com" || h.hasSuffix(".push.apple.com") || h == "fcm.googleapis.com"
      || h.hasSuffix(".push.services.mozilla.com") || h == "updates.push.services.mozilla.com"
      || h.hasSuffix(".notify.windows.com")
  }

  static func send(endpoint: String, p256dh: String, auth: String, payload: String,
                   done: @escaping (Int) -> Void) {
    guard let url = URL(string: endpoint), allowed(url),
      let uaPub = unb64u(p256dh), let authSecret = unb64u(auth),
      let ua = try? P256.KeyAgreement.PublicKey(x963Representation: uaPub)
    else { done(-1); return }
    do {
      // RFC 8291 aes128gcm
      let eph = P256.KeyAgreement.PrivateKey()
      let asPub = eph.publicKey.x963Representation
      let shared = try eph.sharedSecretFromKeyAgreement(with: ua)
      let ecdh = shared.withUnsafeBytes { Data($0) }
      let prkKey = HKDF<SHA256>.extract(inputKeyMaterial: SymmetricKey(data: ecdh), salt: authSecret)
      var keyInfo = Data("WebPush: info".utf8); keyInfo.append(0); keyInfo.append(uaPub); keyInfo.append(asPub)
      let ikm = HKDF<SHA256>.expand(pseudoRandomKey: prkKey, info: keyInfo, outputByteCount: 32)
      var salt = Data(count: 16)
      _ = salt.withUnsafeMutableBytes { SecRandomCopyBytes(kSecRandomDefault, 16, $0.baseAddress!) }
      let prk = HKDF<SHA256>.extract(inputKeyMaterial: ikm, salt: salt)
      var cekInfo = Data("Content-Encoding: aes128gcm".utf8); cekInfo.append(0)
      var nonceInfo = Data("Content-Encoding: nonce".utf8); nonceInfo.append(0)
      let cek = HKDF<SHA256>.expand(pseudoRandomKey: prk, info: cekInfo, outputByteCount: 16)
      let nonce = HKDF<SHA256>.expand(pseudoRandomKey: prk, info: nonceInfo, outputByteCount: 12)
        .withUnsafeBytes { Data($0) }
      var plain = Data(payload.utf8); plain.append(2) // last record
      let sealed = try AES.GCM.seal(plain, using: cek, nonce: AES.GCM.Nonce(data: nonce))
      var body = salt
      body.append(contentsOf: [0, 0, 0x10, 0]) // record size 4096
      body.append(UInt8(asPub.count)); body.append(asPub)
      body.append(sealed.ciphertext); body.append(sealed.tag)

      // RFC 8292 VAPID
      let aud = "\(url.scheme!)://\(url.host!)"
      let header = b64u(Data(#"{"typ":"JWT","alg":"ES256"}"#.utf8))
      let exp = Int(Date().timeIntervalSince1970) + 12 * 3600
      let claims = b64u(Data(#"{"aud":"\#(aud)","exp":\#(exp),"sub":"https://hostpocket-app.vercel.app"}"#.utf8))
      let signing = "\(header).\(claims)"
      let sig = try key().signature(for: Data(signing.utf8)).rawRepresentation
      let jwt = "\(signing).\(b64u(sig))"

      var req = URLRequest(url: url, timeoutInterval: 15)
      req.httpMethod = "POST"
      req.setValue("vapid t=\(jwt), k=\(publicKeyB64())", forHTTPHeaderField: "Authorization")
      req.setValue("aes128gcm", forHTTPHeaderField: "Content-Encoding")
      req.setValue("application/octet-stream", forHTTPHeaderField: "Content-Type")
      req.setValue("3600", forHTTPHeaderField: "TTL")
      req.setValue("high", forHTTPHeaderField: "Urgency")
      req.httpBody = body
      URLSession.shared.dataTask(with: req) { _, resp, _ in
        done((resp as? HTTPURLResponse)?.statusCode ?? 0)
      }.resume()
    } catch {
      done(-2)
    }
  }
}

/// Is the focused UI element something you type into?
enum FrontFocus {
  static let roles: Set<String> = ["AXTextField", "AXTextArea", "AXComboBox", "AXSearchField"]
  static func textFocused() -> Bool {
    guard AXIsProcessTrusted() else { return false }
    let sys = AXUIElementCreateSystemWide()
    AXUIElementSetMessagingTimeout(sys, 0.25)
    var f: CFTypeRef?
    guard AXUIElementCopyAttributeValue(sys, kAXFocusedUIElementAttribute as CFString, &f) == .success,
      let fv = f, CFGetTypeID(fv) == AXUIElementGetTypeID() else { return false }
    let el = fv as! AXUIElement
    var r: CFTypeRef?
    let role = AXUIElementCopyAttributeValue(el, kAXRoleAttribute as CFString, &r) == .success
      ? (r as? String ?? "") : ""
    if roles.contains(role) { return true }
    // Web pages / Electron: contenteditable areas report AXWebArea or groups
    // with a settable value or an insertion point.
    var settable: DarwinBoolean = false
    if AXUIElementIsAttributeSettable(el, kAXValueAttribute as CFString, &settable) == .success,
      settable.boolValue, role != "AXSlider", role != "AXCheckBox" { return true }
    var ip: CFTypeRef?
    return AXUIElementCopyAttributeValue(el, "AXInsertionPointLineNumber" as CFString, &ip) == .success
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

/// Private but long-stable AX → CGWindowID bridge (used by every window
/// manager on macOS). Lets us raise EXACTLY the window the phone picked.
@_silgen_name("_AXUIElementGetWindow")
func _AXUIElementGetWindow(_ el: AXUIElement, _ wid: UnsafeMutablePointer<CGWindowID>) -> AXError

enum TetherWindows {
  static func app(_ path: String) -> NSRunningApplication? {
    NSWorkspace.shared.runningApplications.first { $0.bundleURL?.path == path }
  }

  /// Real document windows of the app (all Spaces, incl. minimized):
  /// layer 0, a sane size, and a title (titles need Screen Recording, which
  /// the host already has for screen sharing).
  static func list(appPath: String) -> [[String: Any]] {
    guard let pid = app(appPath)?.processIdentifier else { return [] }
    let info = CGWindowListCopyWindowInfo(
      [.optionAll, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] ?? []
    var minimized = Set<CGWindowID>()
    let axApp = AXUIElementCreateApplication(pid)
    AXUIElementSetMessagingTimeout(axApp, 0.8) // never hang on a busy app
    var raw: CFTypeRef?
    if AXUIElementCopyAttributeValue(axApp, kAXWindowsAttribute as CFString, &raw) == .success,
      let axWins = raw as? [AXUIElement]
    {
      for w in axWins {
        var id: CGWindowID = 0
        var m: CFTypeRef?
        if _AXUIElementGetWindow(w, &id) == .success,
          AXUIElementCopyAttributeValue(w, kAXMinimizedAttribute as CFString, &m) == .success,
          (m as? Bool) == true
        {
          minimized.insert(id)
        }
      }
    }
    var out: [[String: Any]] = []
    for w in info {
      guard (w[kCGWindowOwnerPID as String] as? Int32) == pid,
        (w[kCGWindowLayer as String] as? Int) == 0,
        let id = w[kCGWindowNumber as String] as? Int,
        let b = w[kCGWindowBounds as String] as? [String: CGFloat],
        let width = b["Width"], let height = b["Height"],
        width >= 40, height >= 30
      else { continue }
      // A titled, normal-layer window is real even when small (a TextEdit
      // window shrunk to 99×105 was missing); tooltips and panels have no title.
      let title = (w[kCGWindowName as String] as? String) ?? ""
      if title.isEmpty { continue }
      out.append([
        "wid": id, "title": title,
        "x": Int(b["X"] ?? 0), "y": Int(b["Y"] ?? 0),
        "w": Int(width), "h": Int(height),
        "onscreen": (w[kCGWindowIsOnscreen as String] as? Bool) ?? false,
        "minimized": minimized.contains(CGWindowID(id)),
      ])
    }
    return out
  }

  /// JPEG previews via ScreenCaptureKit (macOS 14+; older → no previews,
  /// the phone shows a title card). One shareable-content fetch per batch.
  static func thumbs(ids: [CGWindowID], maxW: Int, done: @escaping ([CGWindowID: Data]) -> Void) {
    guard #available(macOS 14.0, *), !ids.isEmpty else { done([:]); return }
    SCShareableContent.getExcludingDesktopWindows(false, onScreenWindowsOnly: false) { content, _ in
      guard let content = content else { done([:]); return }
      let wanted = content.windows.filter { ids.contains($0.windowID) }
      if wanted.isEmpty { done([:]); return }
      var out: [CGWindowID: Data] = [:]
      let lock = NSLock()
      let group = DispatchGroup()
      for win in wanted {
        group.enter()
        let filter = SCContentFilter(desktopIndependentWindow: win)
        let cfg = SCStreamConfiguration()
        let scale = min(1.0, Double(maxW) / max(1.0, Double(win.frame.width)))
        cfg.width = max(64, Int(Double(win.frame.width) * scale))
        cfg.height = max(48, Int(Double(win.frame.height) * scale))
        cfg.showsCursor = false
        SCScreenshotManager.captureImage(contentFilter: filter, configuration: cfg) { img, _ in
          if let img = img,
            let jpg = NSBitmapImageRep(cgImage: img).representation(
              using: .jpeg, properties: [.compressionFactor: 0.55])
          {
            lock.lock()
            out[win.windowID] = jpg
            lock.unlock()
          }
          group.leave()
        }
      }
      group.notify(queue: .global()) { done(out) }
    }
  }

  /// Raise one specific window (un-minimizing if needed). AX only — safe
  /// off the main thread; the caller activates the app on main.
  static func raise(appPath: String, wid: CGWindowID) -> Bool {
    guard let running = app(appPath) else { return false }
    let axApp = AXUIElementCreateApplication(running.processIdentifier)
    AXUIElementSetMessagingTimeout(axApp, 0.8)
    var raw: CFTypeRef?
    var raised = false
    if AXUIElementCopyAttributeValue(axApp, kAXWindowsAttribute as CFString, &raw) == .success,
      let axWins = raw as? [AXUIElement]
    {
      for w in axWins {
        var id: CGWindowID = 0
        guard _AXUIElementGetWindow(w, &id) == .success, id == wid else { continue }
        AXUIElementSetAttributeValue(w, kAXMinimizedAttribute as CFString, kCFBooleanFalse)
        AXUIElementSetAttributeValue(w, kAXMainAttribute as CFString, kCFBooleanTrue)
        AXUIElementPerformAction(w, kAXRaiseAction as CFString)
        raised = true
        break
      }
    }
    return raised
  }
}

/// The named things in the window in front (buttons, fields, links, text) with
/// their place, from the accessibility tree. Lets an agent press "Save" instead
/// of guessing where it is in a picture.
enum ScreenWords {
  static let kinds: [String: String] = [
    "AXButton": "button", "AXMenuButton": "button", "AXPopUpButton": "menu",
    "AXCheckBox": "checkbox", "AXRadioButton": "option", "AXTextField": "field",
    "AXTextArea": "field", "AXSearchField": "field", "AXComboBox": "field",
    "AXLink": "link", "AXMenuItem": "menu item", "AXMenuBarItem": "menu",
    "AXTab": "tab", "AXStaticText": "text", "AXHeading": "text",
    "AXRow": "row", "AXCell": "cell", "AXImage": "image", "AXSlider": "slider",
    "AXDisclosureTriangle": "button", "AXIncrementor": "button",
  ]

  static func read() -> [String: Any] {
    guard AXIsProcessTrusted() else { return ["error": "permission"] }
    var front: NSRunningApplication?
    DispatchQueue.main.sync { front = NSWorkspace.shared.frontmostApplication }
    guard let app = front else { return ["error": "none"] }
    let name = app.localizedName ?? ""
    if app.processIdentifier == ProcessInfo.processInfo.processIdentifier {
      return ["app": name, "own": true, "items": []]
    }
    let ax = AXUIElementCreateApplication(app.processIdentifier)
    AXUIElementSetMessagingTimeout(ax, 0.6)
    var out = walk(ax)
    if out.items.count < 25 {
      // Browsers and Electron apps describe their pages only when asked.
      let electron = AXUIElementSetAttributeValue(ax, "AXManualAccessibility" as CFString, kCFBooleanTrue) == .success
      if !electron { AXUIElementSetAttributeValue(ax, "AXEnhancedUserInterface" as CFString, kCFBooleanTrue) }
      for _ in 0..<4 {
        Thread.sleep(forTimeInterval: 0.35)
        let again = walk(ax)
        let grown = again.items.count > out.items.count
        if grown { out = again } else if out.items.count >= 25 { break }
      }
      if !electron { AXUIElementSetAttributeValue(ax, "AXEnhancedUserInterface" as CFString, kCFBooleanFalse) }
    }
    // Stable ids: the same element keeps its number across reads of this app,
    // so "e12" still means that button after the screen changes around it.
    refsLock.lock()
    if knownPid != app.processIdentifier || refs.count > 3000 {
      refs = []
      knownAt = [:]
      knownPid = app.processIdentifier
    }
    var items = out.items
    for (i, e) in out.found.enumerated() {
      let h = CFHash(e)
      var id = 0
      for j in knownAt[h] ?? [] where CFEqual(refs[j - 1], e) { id = j; break }
      if id == 0 {
        refs.append(e)
        id = refs.count
        knownAt[h, default: []].append(id)
      }
      items[i]["ref"] = id
    }
    refsLock.unlock()
    return ["app": name, "window": out.title, "items": items, "more": out.more]
  }

  private static func get(_ e: AXUIElement, _ a: String) -> CFTypeRef? {
    var v: CFTypeRef?
    return AXUIElementCopyAttributeValue(e, a as CFString, &v) == .success ? v : nil
  }

  /// Elements of the last read, by ref (1-based). Lets an agent act on
  /// "e12" exactly, and press it without moving the owner's pointer.
  private static var refs: [AXUIElement] = []
  private static var knownAt: [CFHashCode: [Int]] = [:]
  private static var knownPid: pid_t = 0
  private static let refsLock = NSLock()

  /// press: AXPress on the element (background, no pointer). focus: make it
  /// the focused element. Returns "ok", "stale" (gone), or "unsupported".
  static func act(ref: Int, action: String) -> String {
    refsLock.lock()
    let el: AXUIElement? = ref >= 1 && ref <= refs.count ? refs[ref - 1] : nil
    refsLock.unlock()
    guard let e = el else { return "stale" }
    AXUIElementSetMessagingTimeout(e, 1.0)
    var r: AXError
    switch action {
    case "press":
      var names: CFArray?
      AXUIElementCopyActionNames(e, &names)
      let list = (names as? [String]) ?? []
      guard list.contains(kAXPressAction) else { return "unsupported" }
      r = AXUIElementPerformAction(e, kAXPressAction as CFString)
    case "focus":
      r = AXUIElementSetAttributeValue(e, kAXFocusedAttribute as CFString, kCFBooleanTrue)
    default:
      return "unsupported"
    }
    switch r {
    case .success: return "ok"
    case .invalidUIElement: return "stale"
    default: return "unsupported"
    }
  }

  private static func walk(_ app: AXUIElement) -> (title: String, items: [[String: Any]], more: Bool, found: [AXUIElement]) {
    var roots: [AXUIElement] = []
    var title = ""
    for a in [kAXFocusedWindowAttribute, kAXMainWindowAttribute] where roots.isEmpty {
      if let w = get(app, a), CFGetTypeID(w) == AXUIElementGetTypeID() {
        let win = w as! AXUIElement
        title = get(win, kAXTitleAttribute) as? String ?? ""
        roots.append(win)
      }
    }
    if let m = get(app, kAXMenuBarAttribute), CFGetTypeID(m) == AXUIElementGetTypeID() {
      roots.append(m as! AXUIElement)
    }
    let names = [kAXRoleAttribute, kAXTitleAttribute, kAXDescriptionAttribute, kAXValueAttribute,
                 kAXPositionAttribute, kAXSizeAttribute, kAXChildrenAttribute, kAXSubroleAttribute,
                 kAXEnabledAttribute, kAXFocusedAttribute, "AXPlaceholderValue", "AXURL"] as CFArray
    var items: [[String: Any]] = []
    var found: [AXUIElement] = []
    var queue = roots, at = 0
    let stop = Date().addingTimeInterval(2.5)
    while at < queue.count, at < 6000, items.count < 300, Date() < stop {
      let e = queue[at]
      at += 1
      var raw: CFArray?
      guard AXUIElementCopyMultipleAttributeValues(e, names, AXCopyMultipleAttributeOptions(), &raw) == .success,
        let v = raw as? [AnyObject], v.count == 12 else { continue }
      let role = v[0] as? String ?? ""
      if let kids = v[6] as? [AXUIElement], role != "AXMenuBarItem" { queue.append(contentsOf: kids.prefix(400)) }
      guard let kind = kinds[role] else { continue }
      var p = CGPoint.zero, z = CGSize.zero
      guard CFGetTypeID(v[4]) == AXValueGetTypeID(), CFGetTypeID(v[5]) == AXValueGetTypeID() else { continue }
      AXValueGetValue(v[4] as! AXValue, .cgPoint, &p)
      AXValueGetValue(v[5] as! AXValue, .cgSize, &z)
      if z.width < 3 || z.height < 3 { continue }
      let secret = (v[7] as? String) == "AXSecureTextField"
      let value = secret ? "" : (v[3] as? String ?? "")
      func text(_ i: Int) -> String { (v[i] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines) }
      var label = text(1)
      if label.isEmpty { label = text(2) }
      if label.isEmpty { label = text(10) }
      if label.isEmpty, kind != "field" { label = value }
      if label.isEmpty, kind != "field" { continue }
      var item: [String: Any] = [
        "kind": secret ? "password field" : kind, "name": String(label.prefix(160)),
        "x": Double(p.x), "y": Double(p.y), "w": Double(z.width), "h": Double(z.height),
      ]
      if kind == "field", !value.isEmpty { item["value"] = String(value.prefix(160)) }
      if kind == "checkbox" || kind == "option", let n = v[3] as? NSNumber { item["on"] = n.intValue != 0 }
      if let on = v[8] as? NSNumber, !on.boolValue { item["off"] = true }
      if let f = v[9] as? NSNumber, f.boolValue { item["focused"] = true }
      // Links carry their address: an agent reads it instead of opening it.
      if let u = v[11] as? URL, let scheme = u.scheme, scheme == "http" || scheme == "https" {
        item["url"] = String(u.absoluteString.prefix(600))
      }
      found.append(e)
      item["ref"] = found.count
      items.append(item)
    }
    return (title, items, at < queue.count, found)
  }
}
