import Cocoa
import FlutterMacOS

/// AppKit owns drawing, keyboard navigation and accessibility. No polling,
/// Flutter overlay, assets or work on the input/video path.
final class MenuBar: NSObject {
  private let channel: FlutterMethodChannel
  // Keep the window and its engine alive after the red close button is used.
  private let window: NSWindow
  private let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
  private var snapshot: [String: Any] = [:]
  private var computerId = ""

  init(channel: FlutterMethodChannel, window: NSWindow) {
    self.channel = channel
    self.window = window
    super.init()
    window.isReleasedWhenClosed = false
    render(status: "Offline", devices: [], pendingName: nil, paused: false, ready: false)
    channel.setMethodCallHandler { [weak self] call, result in
      guard let self = self else { result(nil); return }
      guard call.method == "update" else {
        result(FlutterMethodNotImplemented)
        return
      }
      guard let args = call.arguments as? [String: Any],
        let status = args["status"] as? String,
        let computerId = args["computerId"] as? String,
        let devices = args["devices"] as? [[String: String]],
        devices.allSatisfy({ $0["id"] != nil && $0["name"] != nil }),
        let paused = args["paused"] as? Bool
      else {
        result(FlutterError(code: "invalid_state", message: "Invalid menu state", details: nil))
        return
      }
      // Repeat snapshots are common during host notifications. Avoid rebuilding
      // or interrupting an open menu when nothing has changed.
      if !NSDictionary(dictionary: self.snapshot).isEqual(to: args) {
        self.snapshot = args
        self.computerId = computerId
        // A withdrawn approval/disconnected device must not remain actionable
        // in a menu that was already open when the state changed.
        self.item.menu?.cancelTracking()
        self.render(status: status, devices: devices,
                    pendingName: args["pendingName"] as? String, paused: paused, ready: true)
      }
      result(nil)
    }
  }

  deinit {
    channel.setMethodCallHandler(nil)
    NSStatusBar.system.removeStatusItem(item)
  }

  func openWindow() {
    NSApp.activate(ignoringOtherApps: true)
    if window.isMiniaturized { window.deminiaturize(nil) }
    window.makeKeyAndOrderFront(nil)
  }

  private func render(status: String, devices: [[String: String]],
                      pendingName: String?, paused: Bool, ready: Bool) {
    let pending = pendingName != nil
    let symbol = pending ? "exclamationmark.circle"
      : (devices.isEmpty ? "iphone" : "iphone.radiowaves.left.and.right")
    let label = "Hostpocket, \(status)" + (pending ? ", approval pending" : "")
    let button = item.button
    if #available(macOS 11.0, *) {
      let image = NSImage(systemSymbolName: symbol, accessibilityDescription: label)
        ?? NSImage(systemSymbolName: "iphone", accessibilityDescription: label)
      image?.isTemplate = true
      button?.image = image
      button?.title = image == nil ? "Hostpocket" : ""
    } else {
      // SF Symbols are unavailable on the project's macOS 10.15 minimum.
      button?.title = "Hostpocket"
    }
    button?.toolTip = label
    button?.setAccessibilityLabel(label)

    let menu = NSMenu(title: "Hostpocket")
    menu.autoenablesItems = false
    menu.addItem(row("Hostpocket"))
    menu.addItem(row(status))
    let copy = row(computerId.isEmpty ? "Computer ID unavailable" : "Computer ID \(computerId)",
                   action: "copyId")
    copy.isEnabled = !computerId.isEmpty
    copy.setAccessibilityLabel(computerId.isEmpty ? "Computer ID unavailable"
                               : "Copy Computer ID \(computerId)")
    menu.addItem(copy)
    menu.addItem(.separator())

    if !devices.isEmpty {
      menu.addItem(row("Connected devices"))
      for device in devices {
        guard let id = device["id"], let name = device["name"] else { continue }
        let entry = row(name)
        entry.isEnabled = true
        let submenu = NSMenu(title: name)
        submenu.autoenablesItems = false
        let disconnect = row("Disconnect", action: "disconnect", arg: id)
        disconnect.setAccessibilityLabel("Disconnect \(name)")
        submenu.addItem(disconnect)
        entry.submenu = submenu
        menu.addItem(entry)
      }
    }
    if let name = pendingName {
      menu.addItem(row("\(name) wants to connect"))
      let allow = row("Allow", action: "allow")
      allow.setAccessibilityLabel("Allow \(name) to connect")
      menu.addItem(allow)
      let deny = row("Deny", action: "deny")
      deny.setAccessibilityLabel("Deny \(name) connection")
      menu.addItem(deny)
    }
    if !devices.isEmpty || pending { menu.addItem(.separator()) }
    let pause = row("Pause sharing", action: paused ? "resume" : "pause")
    pause.state = paused ? .on : .off
    pause.isEnabled = ready
    menu.addItem(pause)
    menu.addItem(row("Open Hostpocket", action: "open", key: "o"))
    menu.addItem(row("Quit Hostpocket", action: "quit", key: "q"))
    item.menu = menu
  }

  private func row(_ title: String, action: String? = nil,
                   arg: String? = nil, key: String = "") -> NSMenuItem {
    let row = NSMenuItem(title: title, action: action == nil ? nil : #selector(selected(_:)),
                         keyEquivalent: key)
    row.target = self
    row.isEnabled = action != nil
    row.setAccessibilityLabel(title)
    if !key.isEmpty { row.keyEquivalentModifierMask = [.command] }
    if let action = action {
      var payload = ["action": action]
      if let arg = arg { payload["arg"] = arg }
      row.representedObject = payload
    }
    return row
  }

  @objc private func selected(_ sender: NSMenuItem) {
    guard let payload = sender.representedObject as? [String: String],
      let action = payload["action"] else { return }
    switch action {
    case "open": openWindow()
    case "copyId":
      NSPasteboard.general.clearContents()
      NSPasteboard.general.setString(computerId, forType: .string)
    case "quit":
      // Deliver the notification before termination, even without a Dart handler.
      channel.invokeMethod(action, arguments: nil) { _ in NSApp.terminate(nil) }
      return
    default: break // Host state changes belong to the Dart host controller.
    }
    channel.invokeMethod(action, arguments: payload["arg"])
  }
}
