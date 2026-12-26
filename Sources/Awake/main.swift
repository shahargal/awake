import AppKit

let arguments = Array(CommandLine.arguments.dropFirst())
if let name = arguments.first, Command.names.contains(name) {
    exit(Remote.run(arguments))
}

let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
// Matches LSUIElement, for runs outside the bundle.
app.setActivationPolicy(.accessory)
app.run()
