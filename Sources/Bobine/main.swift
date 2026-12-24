import AppKit

if CommandLine.arguments.contains("--selftest") { exit(SelfTest.run()) }
if CommandLine.arguments.contains("--selftest-reseau") { exit(SelfTest.network()) }
let app = NSApplication.shared, delegate = AppDelegate()
app.setActivationPolicy(.regular); app.mainMenu = AppDelegate.menu(); app.delegate = delegate
app.run()
