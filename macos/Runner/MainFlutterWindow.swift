import Cocoa
import FlutterMacOS

#if arch(x86_64)
/// Intel Macs draw with Skia, not Impeller (Flutter's default there since
/// 3.47). Impeller's full-screen 4x MSAA layers are memoryless on Apple's own
/// graphics only; an Intel Mac has to allocate them, 200-400 MB each on a 5K
/// iMac, and every page change took 0.2-0.9 s a frame (GitHub #63, 2017 iMac).
/// The engine asks the project object for `enableImpeller`, whose built-in
/// answer comes from Info.plist, the same for both kinds of Mac.
/// To compare: `open -a VesperTV --args --impeller`.
private final class IntelDartProject: FlutterDartProject {
  @objc func enableImpeller() -> Bool {
    return CommandLine.arguments.contains("--impeller")
  }

  /// The engine looks for this file in the bundle of the project's class: the
  /// app's for this one, where it isn't (an empty window).
  @objc func ICUDataPath() -> String? {
    return Bundle(for: FlutterDartProject.self)
      .path(forResource: "icudtl.dat", ofType: nil)
  }
}
#endif

class MainFlutterWindow: NSWindow {
  override func awakeFromNib() {
#if arch(x86_64)
    let flutterViewController = FlutterViewController(
      project: IntelDartProject(precompiledDartBundle: nil))
#else
    let flutterViewController = FlutterViewController()
#endif
    let windowFrame = self.frame
    self.contentViewController = flutterViewController
    self.setFrame(windowFrame, display: true)

    RegisterGeneratedPlugins(registry: flutterViewController)

    super.awakeFromNib()
  }
}
