import Flutter
import UIKit

@main
@objc class AppDelegate: FlutterAppDelegate, FlutterImplicitEngineDelegate {
  private var relink: AppleRelink?
  override func application(
    _ application: UIApplication,
    didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
  ) -> Bool {
    return super.application(application, didFinishLaunchingWithOptions: launchOptions)
  }

  func didInitializeImplicitFlutterEngine(_ engineBridge: FlutterImplicitEngineBridge) {
    if let registrar = engineBridge.pluginRegistry.registrar(forPlugin: "RelinkMobile") {
      registrar.register(GlassFactory(), withId: "dev.skyonet.sky_relink/glass")
      relink = AppleRelink(registrar.messenger())
    }
    GeneratedPluginRegistrant.register(with: engineBridge.pluginRegistry)
  }
}

private final class GlassFactory: NSObject, FlutterPlatformViewFactory {
  func create(withFrame frame: CGRect, viewIdentifier viewId: Int64, arguments args: Any?) -> FlutterPlatformView {
    return GlassSurface(frame: frame)
  }
}

private final class GlassSurface: NSObject, FlutterPlatformView {
  private let surface: UIVisualEffectView
  init(frame: CGRect) {
    let effect: UIVisualEffect
    #if compiler(>=6.2)
    if #available(iOS 26.0, *) { effect = UIGlassEffect(style: .regular) }
    else { effect = UIBlurEffect(style: .systemThinMaterialDark) }
    #else
    effect = UIBlurEffect(style: .systemThinMaterialDark)
    #endif
    surface = UIVisualEffectView(effect: effect)
    surface.frame = frame
    surface.isUserInteractionEnabled = false
    surface.layer.cornerRadius = 28
    surface.clipsToBounds = true
    super.init()
  }
  func view() -> UIView { surface }
}
