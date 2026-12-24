import AppKit

if CommandLine.arguments.contains("--selftest") { exit(SelfTest.run()) }
let app = NSApplication.shared, delegate = AppDelegate()
app.setActivationPolicy(.regular); app.mainMenu = AppDelegate.menu(); app.delegate = delegate
app.run()
