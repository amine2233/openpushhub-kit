import Foundation
import PushCtlCommands

await exit(PushCtl.run(arguments: Array(CommandLine.arguments.dropFirst())))
