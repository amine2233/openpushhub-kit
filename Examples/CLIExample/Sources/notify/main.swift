import Foundation
import NotifyCommands

// The composition root: the real environment, streams and HTTP client (`NotifyContext.live`).
exit(await Notify.run(arguments: Array(CommandLine.arguments.dropFirst())))
