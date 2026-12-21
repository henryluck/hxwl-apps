import Foundation

// MARK: - 家庭消息分页（Task 36；服务端 families.py `list_log`：before 为 createdAt 毫秒游标，
// 严格小于才命中；limit 默认 50 最大 100；返回按写入倒序）

/// 家庭消息（`family/log`）的分页游标与合并纯函数。
public enum FamilyLogPaging {
    /// 每页条数（客户端取服务端默认值 50）
    public static let pageSize = 50

    /// 下一页游标：已加载列表中最旧一条的 `createdAt`（服务端 `created_at < before` 才命中）。
    /// 空列表返回 nil（首页请求不带 before）。
    public static func nextBefore(_ items: [FamilyLogItem]) -> Int64? {
        items.map(\.createdAt).min()
    }

    /// 是否还有下一页：本页条数不足 pageSize 视为到底。
    public static func hasMore(pageCount: Int) -> Bool {
        pageCount >= pageSize
    }

    /// 合并下一页：按 `id` 去重（游标期间新增的条目可能与首页重叠），按 `createdAt` 降序、
    /// 同刻按 `id` 降序（新写的在前，与服务端 `ORDER BY id DESC` 同口径）。
    public static func merge(_ loaded: [FamilyLogItem], page: [FamilyLogItem]) -> [FamilyLogItem] {
        var seen = Set(loaded.map(\.id))
        var combined = loaded
        for item in page where seen.insert(item.id).inserted {
            combined.append(item)
        }
        return combined.sorted {
            $0.createdAt != $1.createdAt ? $0.createdAt > $1.createdAt : $0.id > $1.id
        }
    }
}
