// TestFlight へ送る前の準備。Apple の窓口(App Store Connect API)に APIキーでつなぎ、
//   1. アプリの識別名(Bundle ID)を登録する(登録済みなら何もしない)
//   2. App Store Connect にアプリの枠があるか確かめる
//   3. 署名に使うチーム番号を、続きの手順へ渡す
import CryptoKit
import Foundation

func stop(_ message: String) -> Never {
    print("::error::\(message)")
    exit(1)
}
func setting(_ name: String) -> String {
    guard let value = ProcessInfo.processInfo.environment[name]?.trimmingCharacters(in: .whitespacesAndNewlines), !value.isEmpty else {
        stop("GitHub の Secrets に \(name) がありません")
    }
    return value
}

let bundleID = "io.github.g27vv9dcnm-cmd.keychanger2"  // ios/project.yml と同じもの
let keyID = setting("ASC_KEY_ID"), issuerID = setting("ASC_ISSUER_ID"), pem = setting("ASC_KEY_P8")

// 通行証(JWT)を作る。有効なのは 10 分だけ。
func makeToken() -> String {
    // 貼るときに改行の形が変わっても読めるように、最初と最後の行の間だけを取り出して、空白と改行を除く
    let head = pem.range(of: "-----BEGIN PRIVATE KEY-----"), tail = pem.range(of: "-----END PRIVATE KEY-----")
    guard let begin = head, let end = tail, begin.upperBound <= end.lowerBound else {
        stop("ASC_KEY_P8 に \(head == nil ? "最初の行(BEGIN PRIVATE KEY)" : "最後の行(END PRIVATE KEY)")がありません。.p8 ファイルの中身を、すべて貼ってください")
    }
    let middle = pem[begin.upperBound..<end.lowerBound].filter { !$0.isWhitespace }
    guard let data = Data(base64Encoded: String(middle)), let key = try? P256.Signing.PrivateKey(derRepresentation: data) else {
        stop("ASC_KEY_P8 の途中が欠けているか、別の文字が混ざっています(\(middle.count) 文字。普通は 200 文字ほど)。もう一度貼ってください")
    }
    func encode(_ data: Data) -> String {
        data.base64EncodedString().replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "=", with: "")
    }
    func json(_ object: [String: Any]) -> String { encode(try! JSONSerialization.data(withJSONObject: object)) }
    let now = Int(Date().timeIntervalSince1970)
    let body = json(["alg": "ES256", "kid": keyID, "typ": "JWT"]) + "."
        + json(["iss": issuerID, "iat": now, "exp": now + 600, "aud": "appstoreconnect-v1"])
    return body + "." + encode(try! key.signature(for: Data(body.utf8)).rawRepresentation)
}
let token = makeToken()

typealias Item = [String: Any]
func ask(_ path: String, query: [String: String] = [:], send body: Item? = nil) async throws -> Any? {
    var address = URLComponents(string: "https://api.appstoreconnect.apple.com/v1/\(path)")!
    if !query.isEmpty { address.queryItems = query.map { URLQueryItem(name: $0.key, value: $0.value) } }
    var request = URLRequest(url: address.url!)
    request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
    if let body {
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONSerialization.data(withJSONObject: body)
    }
    let (data, response) = try await URLSession.shared.data(for: request)
    let code = (response as! HTTPURLResponse).statusCode
    let answer = try? JSONSerialization.jsonObject(with: data) as? Item
    guard 200..<300 ~= code else {
        let details = (answer?["errors"] as? [Item] ?? []).compactMap { $0["detail"] as? String }.joined(separator: " / ")
        stop("Apple から断られました(\(path)、\(code)): \(details)")
    }
    return answer?["data"]
}
func attribute(_ item: Item?, _ name: String) -> String? { (item?["attributes"] as? Item)?[name] as? String }

// 探した結果には似た名前も混ざるので、ぴったり同じものだけを選ぶ
let known = try await ask("bundleIds", query: ["filter[identifier]": bundleID, "limit": "200"]) as? [Item]
var registered = known?.first { attribute($0, "identifier") == bundleID }
if registered == nil {
    registered = try await ask("bundleIds", send: ["data": [
        "type": "bundleIds", "attributes": ["identifier": bundleID, "name": "KeyChanger2", "platform": "IOS"],
    ]]) as? Item
    print("識別名 \(bundleID) を登録しました")
}
guard let team = attribute(registered, "seedId") else { stop("チーム番号を読み取れませんでした") }

let apps = try await ask("apps", query: ["filter[bundleId]": bundleID]) as? [Item]
guard apps?.contains(where: { attribute($0, "bundleId") == bundleID }) == true else {
    stop("App Store Connect にアプリの枠がまだありません。「新規アプリ」で、バンドルID \(bundleID) を選んで作ってください")
}

print("::add-mask::\(team)")
let output = FileHandle(forWritingAtPath: setting("GITHUB_ENV"))!
output.seekToEndOfFile()
output.write(Data("TEAM_ID=\(team)\n".utf8))
print("準備ができました")
