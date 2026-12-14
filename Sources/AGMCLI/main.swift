import AGMDomain
import AGMWire
import Foundation

let args = Array(CommandLine.arguments.dropFirst())

if args.isEmpty || args == ["--help"] {
  print(
    """
    agm projects | status | branch | fetch | conflicts | continue | abort
    agm push [--set-upstream] [--force-with-lease <expected-40-hex-sha>]
    agm pull [--merge | --rebase]
    agm merge <branch> | rebase <branch>
    Options: --project <id|name|absolute path> (default: current directory)
    """)
  exit(0)
}

let result = (try? Arguments.parse(args)).map(Wire.send) ?? Response(.invalid)
print(String(decoding: Wire.json(result), as: UTF8.self))
exit(result.success ? 0 : 1)
