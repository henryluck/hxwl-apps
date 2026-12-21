import Foundation

// MARK: - 动态页组合纯函数（Task 39）

/// 动态页类型筛选（原型 child.html `types` 表 + 「全部类型」；
/// rawValue 即服务端 `activity/history` 的 types 值，未知值服务端直接忽略）。
public enum HistoryFilter: String, CaseIterable {
    case all
    case place
    case greet
    case peace
    case inactivity
    case sos

    /// 筛选按钮文案（原型 `types={place:'地点进出',greet:'日常问候',peace:'报平安',
    /// inactivity:'久未出门',sos:'SOS 求助'}` 与 `all:'全部类型'`）
    public var label: String {
        switch self {
        case .all: return "全部类型"
        case .place: return "地点进出"
        case .greet: return "日常问候"
        case .peace: return "报平安"
        case .inactivity: return "久未出门"
        case .sos: return "SOS 求助"
        }
    }

    /// 请求体里的 types（全部类型 = nil 不传）
    public var serverTypes: [String]? {
        self == .all ? nil : [rawValue]
    }
}

// MARK: 久未出门 → 已记录到离开家（spec 附录 A）

/// spec 附录 A：「久未出门后记录到外出 → 动态里补充『N 点 M 分已记录到离开家』」。
/// 服务端不下发该补充（events 相互独立），由客户端在同父母的条目集合上拼接；
/// 「无名称坐标的地点事件、久未出门时长未知」按原样展示，不补写、不推算（附录 A 末行）。
public enum InactivityOutingNote {

    /// 北京时间「N 点 M 分已记录到离开家」（N/M 不补零，与「N 点 M 分」措辞一致）
    public static func note(outingAt: Millis) -> String {
        let key = TimeText.clock(outingAt)                       // "HH:mm"
        let parts = key.split(separator: ":")
        let hour = parts.first.map { Int($0) ?? 0 } ?? 0
        let minute = parts.last.map { Int($0) ?? 0 } ?? 0
        return "\(hour) 点 \(minute) 分已记录到离开家"
    }

    /// 为一条久未出门条目找补充文案：同父母（whoId）、晚于该事件、
    /// 最早的一条「离开家」（place.action == "out" 且 isHome）。
    /// 找不到返回 nil（没有外出记录就不显示，不推算）。
    public static func supplement(for item: FeedItem, in items: [FeedItem]) -> String? {
        guard item.kind == FeedItemKind.inactivity.rawValue else { return nil }
        let outs = items.filter { candidate in
            guard candidate.kind == FeedItemKind.place.rawValue,
                  candidate.whoId == item.whoId,
                  candidate.at >= item.at,
                  let place = candidate.place,
                  place.action == "out", place.isHome else { return false }
            return true
        }
        guard let first = outs.min(by: { $0.at < $1.at }) else { return nil }
        return note(outingAt: first.at)
    }
}
