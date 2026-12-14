import AGMDomain
import AGMWire
import Foundation

/// 공통 Git 작업과 MCP 도구의 입력 형식을 연결합니다.
enum Tools {
  /// 작업별 필수 인자와 허용된 선택 인자를 공개합니다.
  static func schema(_ action: Action) -> [String: Any] {
    var props: [String: Any] = [
      "project": [
        "type": "string",
        "description": "Registered project UUID, unique name or absolute path.",
      ]
    ]

    var required = action == .projects ? [] : ["project"]

    switch action {
    case .push:
      props["upstream"] = ["type": "boolean"]
      props["lease"] = [
        "type": "string",
        "pattern": "^[a-f0-9]{40}$",
        "description": "Force only if explicitly requested and remote still matches this SHA",
      ]

    case .pull:
      props["strategy"] = ["enum": ["ff-only", "merge", "rebase"]]

    case .merge, .rebase:
      props["source"] = ["type": "string"]
      required.append("source")

    default:
      break
    }

    return [
      "name": action.tool,
      "description":
        "Git \(action.rawValue) via AgentGitManager. Do not mutate without user direction.",
      "inputSchema": [
        "type": "object",
        "properties": props,
        "required": required,
        "additionalProperties": false,
      ],
    ]
  }

  /// 도구 이름과 인자를 검증한 뒤 공통 작업 요청으로 변환합니다.
  static func request(_ params: [String: Any]) throws -> Request {
    guard let action = Action.allCases.first(where: { $0.tool == params["name"] as? String }) else {
      throw Failure.invalid
    }

    let args = params["arguments"] as? [String: Any] ?? [:]

    let schema = schema(action)["inputSchema"] as! [String: Any]
    let props = schema["properties"] as! [String: Any]

    guard args.keys.allSatisfy({ props[$0] != nil }),
      action == .projects || !(args["project"] as? String ?? "").isEmpty
    else {
      throw Failure.invalid
    }

    var defaults =
      try JSONSerialization.jsonObject(with: Wire.json(Request(action, project: "")))
      as! [String: Any]

    defaults.merge(args) { _, new in new }

    let request = try JSONDecoder().decode(
      Request.self, from: JSONSerialization.data(withJSONObject: defaults))

    try request.validate()

    return request
  }
}
