// 2Displays (emissor, MacBook): creates the virtual display, captures it and sends it to the iMac (#9).
import AppKit
import TwoDisplaysKit

switch AppLaunch.decide(arguments: CommandLine.arguments) {
case .selfTest:
    exit(AppLaunch.runSelfTest(.sender))
case .refuseInTests:
    FileHandle.standardError.write(Data((AppLaunch.refusalMessage + "\n").utf8))
    exit(4)
case .run:
    let app = NSApplication.shared
    let delegate = SenderAppDelegate()
    app.delegate = delegate
    app.setActivationPolicy(.regular)
    app.run()
}
