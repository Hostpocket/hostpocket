import Cocoa
import FlutterMacOS

@main
class AppDelegate: FlutterAppDelegate {
  var menuBar: MenuBar?

  override func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
    return menuBar == nil
  }

  override func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
    if !flag, let menuBar = menuBar {
      menuBar.openWindow()
      return false
    }
    return true
  }

  override func applicationSupportsSecureRestorableState(_ app: NSApplication) -> Bool {
    return true
  }
}
