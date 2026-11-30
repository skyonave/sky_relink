import Cocoa
import FlutterMacOS

class MainFlutterWindow: NSWindow {
  private var relink: AppleRelink?
  override func awakeFromNib() {
    let flutterViewController = FlutterViewController()
    let windowFrame = self.frame
    self.contentViewController = flutterViewController
    self.setFrame(windowFrame, display: true)

    relink = AppleRelink(flutterViewController.engine.binaryMessenger)
    backgroundColor = NSColor(srgbRed:23/255, green:23/255, blue:25/255, alpha:1)
    RegisterGeneratedPlugins(registry: flutterViewController)

    super.awakeFromNib()
  }
}
