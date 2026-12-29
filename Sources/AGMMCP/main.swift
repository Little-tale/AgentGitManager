import AGMDomain
import AGMWire
import Foundation

/// JSON-RPC 메시지에서 사용하는 키와 값의 모음입니다.
typealias Object = [String: Any]

/// 표준 입력 한 줄을 처리하고 응답이 필요 없는 알림에는 nil을 반환합니다.
func handle(_ line: String) -> Object? {
  guard let obj = try? JSONSerialization.jsonObject(with: Data(line.utf8)) as? Object else {
    return ["jsonrpc": "2.0", "id": NSNull(), "error": ["code": -32700, "message": "Parse error"]]
  }

  guard let id = obj["id"] else {
    return nil
  }

  let params = obj["params"] as? Object ?? [:]
  var output: Object = ["jsonrpc": "2.0", "id": id]

  switch obj["method"] as? String {
  case "initialize":
    let version = params["protocolVersion"] as? String ?? ""

    output["result"] = [
      "protocolVersion": ["2024-11-05", "2025-03-26", "2025-06-18", "2025-11-25"].contains(version)
        ? version : "2025-06-18",
      "serverInfo": ["name": "AgentGitManager", "version": "0.1.10"],
      "capabilities": ["tools": Object()],
    ]

  case "ping":
    output["result"] = Object()

  case "tools/list":
    output["result"] = ["tools": Action.allCases.map(Tools.schema)]

  case "tools/call":
    guard let r = try? Tools.request(params) else {
      output["error"] = ["code": -32602, "message": "Invalid tool arguments"]

      break
    }

    let result = Wire.send(r)

    let bytes = Wire.json(result)
    var structured = (try? JSONSerialization.jsonObject(with: bytes) as? Object) ?? [:]

    if requestIsConflictQuery(r, result) {
      structured["conflicts"] = result.items
    }

    output["result"] = [
      "isError": !result.success,
      "structuredContent": structured,
      "content": [["type": "text", "text": String(decoding: bytes, as: UTF8.self)]],
    ]

  default:
    output["error"] = ["code": -32601, "message": "Unknown method"]
  }

  return output
}

/// 결과 목록을 충돌 파일 목록으로도 제공해야 하는지 판단합니다.
func requestIsConflictQuery(_ r: Request, _ result: Response) -> Bool {
  r.action == .conflicts || result.code == Failure.conflict.rawValue
}

while let line = readLine() {
  if let response = handle(line), var data = try? JSONSerialization.data(withJSONObject: response) {
    data.append(10)

    FileHandle.standardOutput.write(data)
  }
}
