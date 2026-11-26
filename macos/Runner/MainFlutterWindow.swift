import Cocoa
import FlutterMacOS

class MainFlutterWindow: NSWindow {
  override func awakeFromNib() {
    let project = FlutterDartProject()
    let cliArgs = Array(CommandLine.arguments.dropFirst())
    project.dartEntrypointArguments = cliArgs
    let flutterViewController = FlutterViewController(project: project)
    let windowFrame = self.frame
    self.contentViewController = flutterViewController
    self.setFrame(windowFrame, display: true)

    RegisterGeneratedPlugins(registry: flutterViewController)

    super.awakeFromNib()

    var profile = ""
    for arg in cliArgs where arg.hasPrefix("--profile=") {
      profile = String(arg.dropFirst("--profile=".count)).trimmingCharacters(in: .whitespacesAndNewlines)
      break
    }
    if profile.isEmpty, let envProfile = ProcessInfo.processInfo.environment["WHYSIGNAGE_PROFILE"] {
      profile = envProfile.trimmingCharacters(in: .whitespacesAndNewlines)
    }
    if !profile.isEmpty {
      self.title = "WhySignage Player (\(profile))"
    }
  }
}
