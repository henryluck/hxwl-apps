import Foundation

// MARK: - 9020 自愈判定（R-46-1：本机已订阅 ∧ 补报完成 → 原请求重试一次）
//
// 家庭业务收到 9020（服务端要求有效订阅）且本机 StoreKit 已订阅（「未登录就先购买」
// 的交易没有令牌、服务端权益缺失）时：静默补报一次权益（storeRestore 口径、不调
// AppStore.sync()），然后重试原请求一次。一次请求最多重试一次；重试不经 9020 处理层，
// 仍 9020 直接走既有分支（R-iOS-5）。

/// 9020 自愈的纯判定（FamilyService 的 9020 分支消费；纯函数便于单测）。
public enum ServerGateSelfHeal {
    /// 是否应在补报后重试原请求：仅当本机权益为已订阅、且补报动作确已发出
    ///（服务端可能已收到权益）时重试。补报未发出（未订阅/无订单/上报失败）不重试——
    /// 服务端状态未变，重试必得同样的 9020，照既有分支重抛，下次 9020 或手动恢复购买再报。
    public static func shouldRetryOriginalRequest(localStatus: SubscriptionStatus,
                                                  entitlementReported: Bool) -> Bool {
        localStatus == .subscribed && entitlementReported
    }
}
