import Cocoa
import FlutterMacOS
import desktop_multi_window

class MainFlutterWindow: NSWindow {
  override func awakeFromNib() {
    let flutterViewController = FlutterViewController()
    let windowFrame = self.frame
    self.contentViewController = flutterViewController
    self.setFrame(windowFrame, display: true)

    RegisterGeneratedPlugins(registry: flutterViewController)

    // Tray panels have their own Flutter engine. Register the generated
    // plugins there as well, otherwise window_manager/tray plugins would be
    // missing from the secondary window.
    FlutterMultiWindowPlugin.setOnWindowCreatedCallback { controller in
      RegisterGeneratedPlugins(registry: controller)
      // Tray panels paint a rounded card, caret and shadow themselves. The
      // native window must be truly transparent, otherwise AppKit fills the
      // shadow apron with opaque black.
      controller.backgroundColor = .clear
      if let window = controller.view.window {
        window.isOpaque = false
        window.backgroundColor = .clear
        window.hasShadow = false
      }
    }

    super.awakeFromNib()
  }
}
