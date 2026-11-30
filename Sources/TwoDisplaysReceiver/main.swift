// 2Displays Receptor (iMac): the full-screen window that shows the MacBook's virtual display (#9).
import AppKit
import TwoDisplaysKit

switch AppLaunch.decide(arguments: CommandLine.arguments) {
case .selfTest:
    exit(AppLaunch.runSelfTest(.receiver))
case .refuseInTests:
    FileHandle.standardError.write(Data((AppLaunch.refusalMessage + "\n").utf8))
    exit(4)
case .run:
    let app = NSApplication.shared
    let delegate = ReceiverAppDelegate()
    app.delegate = delegate
    app.setActivationPolicy(.regular)
    app.run()
}
