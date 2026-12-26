import Cocoa
import FlutterMacOS

class MainFlutterWindow: NSWindow {
  override func awakeFromNib() {
    let flutterViewController = FlutterViewController()
    let windowFrame = self.frame
    self.contentViewController = flutterViewController
    self.setFrame(windowFrame, display: true)
    contentMinSize = NSSize(width: 720, height: 480)
    setFrameAutosaveName("NewEraTVMainWindow")
    if !setFrameUsingName("NewEraTVMainWindow") {
      center()
    }

    RegisterGeneratedPlugins(registry: flutterViewController)

    super.awakeFromNib()
  }
}
