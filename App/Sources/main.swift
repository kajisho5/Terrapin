import AppKit

// 確認用の起動オプション（画面を出さずに終了する）。
let arguments = CommandLine.arguments
if arguments.contains("--register-agent") { exit(CommandLineTools.registerAgent()) }
if arguments.contains("--ping") { exit(CommandLineTools.ping()) }
if arguments.contains(CommandLineTools.unregisterFlag) { exit(CommandLineTools.unregisterAgent()) }
if arguments.contains(CommandLineTools.reregisterFlag) {
    exit(CommandLineTools.reregisterAgent(showSettingsAfterwards: arguments.contains(CommandLineTools.showSettingsFlag)))
}
if arguments.contains(CommandLineTools.agentIdentityFlag) { exit(CommandLineTools.agentIdentity()) }

let application = NSApplication.shared
let appDelegate = AppDelegate()
application.delegate = appDelegate
application.run()
