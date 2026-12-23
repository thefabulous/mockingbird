import ArgumentParser
import Foundation
import MockingbirdGenerator

/// Whether ArgumentParser threw the error itself, for example `CleanExit` or its internal
/// `CommandError` for `--help` and `--version`. ArgumentParser prints those with its own text.
/// A `ValidationError` thrown from `run()` is excluded: it would print the root usage, not the
/// usage of the subcommand that failed.
func isArgumentParserError(_ error: Error) -> Bool {
  guard !(error is ValidationError) else { return false }
  return String(reflecting: type(of: error)).hasPrefix("ArgumentParser.")
}

/// Let ArgumentParser print the usage, version or error text and exit with the matching code
/// (0 for help and version).
func exitWithArgumentParserError(_ error: Error) -> Never {
  flushLogs()
  Mockingbird.exit(withError: error)
}

func main() -> Int32 {
  defer { flushLogs() }
  var command: ParsableCommand
  do {
    command = try Mockingbird.parseAsRoot()
  } catch {
    exitWithArgumentParserError(error)
  }
  do {
    // `--help` and `help` parse into ArgumentParser's help command, which throws from `run()`.
    try command.run()
    return 0
  } catch {
    if isArgumentParserError(error) { exitWithArgumentParserError(error) }
    logError(error)
    return 1
  }
}

exit(main())
