import Cocoa
import FlutterMacOS

class MainFlutterWindow: NSWindow {
  private var immersiveActivity: NSObjectProtocol?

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

    let immersive = FlutterMethodChannel(
      name: "neweratv/immersive_playback",
      binaryMessenger: flutterViewController.engine.binaryMessenger
    )
    immersive.setMethodCallHandler { [weak self] call, result in
      guard let self else { return }
      switch call.method {
      case "enter":
        if immersiveActivity == nil {
          immersiveActivity = ProcessInfo.processInfo.beginActivity(
            options: [.idleDisplaySleepDisabled, .idleSystemSleepDisabled],
            reason: "NewEraTV immersive playback"
          )
        }
        result(nil)
      case "leave":
        if let activity = immersiveActivity {
          ProcessInfo.processInfo.endActivity(activity)
          immersiveActivity = nil
        }
        result(nil)
      default:
        result(FlutterMethodNotImplemented)
      }
    }

    super.awakeFromNib()
  }

  override func close() {
    if let activity = immersiveActivity {
      ProcessInfo.processInfo.endActivity(activity)
      immersiveActivity = nil
    }
    super.close()
  }
}
