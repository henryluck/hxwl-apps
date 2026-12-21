import Foundation

// MARK: - spec.local.json 深合并（Task 26；在 JSONValue 层）
//
// 真实凭据写在 git 忽略的 Resources/spec.local.json，启动时深合并覆盖 spec.json 占位值（契约 §1）。
// 规则：两侧都是 object → 逐键递归；否则 local 覆盖 base（数组整体替换）。
// local 缺的键保留 base；不支持用 null 删键（字段契约只增不删）。

public enum SpecMerger {
    /// local 深覆盖 base，返回合并结果（入参不变）。
    public static func merge(base: JSONValue, local: JSONValue) -> JSONValue {
        switch (base, local) {
        case let (.object(b), .object(l)):
            var out = b
            for (key, localValue) in l {
                out[key] = merge(base: b[key] ?? .null, local: localValue)
            }
            return .object(out)
        default:
            return local
        }
    }

    /// Data 便捷入口：两侧都按 JSON 解析；base 解析失败按空对象处理，local 解析失败原样返回 base。
    public static func merge(baseData: Data, localData: Data) throws -> Data {
        let base = (try? JSONDecoder().decode(JSONValue.self, from: baseData)) ?? .object([:])
        guard let local = try? JSONDecoder().decode(JSONValue.self, from: localData) else {
            return baseData
        }
        let merged = merge(base: base, local: local)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        return try encoder.encode(merged)
    }
}
