import AGMDomain
import Foundation

/// CLI 인자를 공통 Git 요청으로 변환하는 파서입니다.
public enum Arguments {
  /// 프로젝트를 생략하면 현재 디렉터리를 사용하고 지원하지 않는 옵션은 거부합니다.
  public static func parse(_ args: [String]) throws -> Request {
    guard let verb = args.first, let op = Action(rawValue: verb) else {
      throw Failure.invalid
    }

    var r = Request(op, project: FileManager.default.currentDirectoryPath)
    var it = args.dropFirst().makeIterator()

    while let arg = it.next() {
      switch arg {
      case "--project":
        guard let id = it.next(), !id.isEmpty else {
          throw Failure.invalid
        }

        r.project = id

      case "--merge", "--rebase":
        guard op == .pull, r.strategy == .ff else {
          throw Failure.invalid
        }

        r.strategy = arg == "--merge" ? .merge : .rebase

      case "--set-upstream":
        r.upstream = true

      case "--force-with-lease":
        guard let oid = it.next() else {
          throw Failure.invalid
        }

        r.lease = oid

      default:
        guard r.source == nil else {
          throw Failure.invalid
        }

        r.source = arg
      }
    }

    try r.validate()

    return r
  }
}
