import Capabilities
import Combine
import CoreKit
import GuardianCore
import Foundation
import UIKit

/// 家庭设置页模型（如何显示我 / 我的电话 / 家庭名称 / 移出成员 / 删除家庭）。
/// 服务端校验先行由 FamilyFieldRules 拦截；全部方法返回 nil = 成功，非 nil = 展示文案。
/// 称呼/电话（updateMe）成功后由 FamilyService 写穿 `session.apply(user:)`（Task 29 修复轮 F2
/// 新增的单点更新 API），读 `session.user` 即为新值；统一重拉 bootstrap 只为同步快照与
/// FamilyService.pendingSos/entitlement（无害的保守刷新）。
@MainActor
public final class FamilySettingsModel: ObservableObject {
    @Published public private(set) var busy = false
    /// 保留：接口签名按前序计划冻结；当前实现未使用（会话写穿都在 FamilyService）
    private let session: SessionStore
    private let familyService: FamilyService
    /// 保留：接口签名按前序计划冻结；当前实现未使用（错误文案经返回值上抛、toast 由调用方弹）
    private let router: AppRouter

    public init(session: SessionStore, familyService: FamilyService, router: AppRouter) {
        self.session = session
        self.familyService = familyService
        self.router = router
    }

    /// 如何显示我（/family/members/me）
    public func saveDisplayName(_ raw: String) async -> String? {
        if let error = FamilyFieldRules.validateDisplayName(raw) { return error }
        let name = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        return await run {
            _ = try await self.familyService.updateMe(displayName: name, phone: nil)
        }
    }

    /// 我的电话（/family/members/me；空串 = 清空）
    public func savePhone(_ raw: String) async -> String? {
        if let error = FamilyFieldRules.validatePhone(raw) { return error }
        let phone = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        return await run {
            _ = try await self.familyService.updateMe(displayName: nil, phone: phone)
        }
    }

    /// 家庭名称（/family/update；仅创建者——非创建者由页面拦截提示）
    public func saveFamilyName(_ raw: String) async -> String? {
        if let error = FamilyFieldRules.validateFamilyName(raw) { return error }
        let name = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        return await run {
            _ = try await self.familyService.updateFamily(name: name)
        }
    }

    /// 移出成员（/family/members/remove；仅创建者）
    public func removeMember(_ member: Member) async -> String? {
        let error = await run {
            _ = try await self.familyService.removeMember(userId: member.userId)
        }
        if error == nil { router.notifyFamilyStateChanged() }   // V4.12.5 L03/L06：被移出者旧页面缓存失效
        return error
    }

    /// 删除家庭（/family/delete；V4.12.5 G 组，仅创建者且仅剩本人）。
    ///
    /// 页面入口已按「创建者 ∧ 其他成员数为 0」前置阻断（不发请求，G04）；这里把服务端四态与请求失败
    /// 分开回给页面（`FamilyDeleteOutcome`），页面据此决定提示与是否重拉快照（G11 / G13 / G12）。
    public func deleteFamily() async -> FamilyDeleteOutcome {
        guard let family = familyService.snapshot?.family else { return .state(.denied) }
        let key = idempotencyKey(for: family)
        busy = true
        defer { busy = false }
        do {
            let resp = try await familyService.deleteFamily(
                familyId: family.id, expectedVersion: family.version, idempotencyKey: key)
            if resp.result == .deleted {
                // 成功：FamilyService 内已重放 bootstrap → `.noFamily`；幂等键使命完成
                Self.pendingDelete = nil
                router.notifyFamilyStateChanged()   // V4.12.5 L07：原家庭缓存页面立即失效
            }
            return .state(resp.result)
        } catch {
            // 结果未知（网络 / 超时 / 5xx）：保留幂等键，下次同版本重试服务端按相同请求返回相同结果；
            // 不把超时当成功。
            Log.warn("家庭设置：删除家庭请求未得到明确结果，保留幂等键等待重试")
            return .failed
        }
    }

    /// 同「家庭 id + 版本号」复用一个幂等键：确认窗内重复点击 / 超时重试命中同一键（服务端重放同一结果）；
    /// RELOAD 后版本变化 → 换新键（旧确认不生效）。
    private func idempotencyKey(for family: FamilyInfo) -> String {
        if let pending = Self.pendingDelete, pending.familyId == family.id,
           pending.version == family.version {
            return pending.key
        }
        let key = UUID().uuidString
        Self.pendingDelete = (family.id, family.version, key)
        return key
    }

    /// 幂等键缓存（@MainActor 类内静态，按家庭 id + 版本号作用域）
    private static var pendingDelete: (familyId: Int, version: Int, key: String)?

    /// 更换我的头像（/family/members/me/avatar；客户端先压 512×512 JPEG）
    public func saveAvatar(_ image: UIImage) async -> String? {
        guard let base64 = AvatarPreprocessor.jpegBase64(image) else {
            return "图片处理失败，请换一张试试"   // 自拟
        }
        return await run {
            _ = try await self.familyService.updateAvatar(base64Image: base64)
        }
    }

    /// 恢复默认头像（/family/members/me 传 avatar: ""）
    public func resetAvatar() async -> String? {
        await run {
            _ = try await self.familyService.clearAvatar()
        }
    }

    /// 统一执行（M-2）：动作成功即成功返回；随后的 bootstrap 只为同步快照，失败降级为日志——
    /// 已生效的变更不因快照刷新失败上报为错误，快照由下次刷新/启动收敛。
    private func run(_ action: @escaping () async throws -> Void) async -> String? {
        guard !busy else { return Self.busyHint }   // M-3：跳过 ≠ 成功（调用方按钮已在 busy 时禁用，此为兜底）
        busy = true
        defer { busy = false }
        do {
            try await action()
        } catch let error as APIError {
            return error.message
        } catch {
            return "网络不给力，请稍后重试"   // 自拟
        }
        do {
            _ = try await familyService.bootstrap()
        } catch {
            // 不带请求细节，无敏感信息
            Log.warn("家庭设置：变更已生效，保存后的快照刷新未完成，等待下次刷新收敛")
        }
        return nil
    }

    /// busy 期间重复触发的固定提示（M-3，自拟）
    static let busyHint = "正在处理，请稍候"
}

/// 删除家庭的结果（V4.12.5 G 组）：服务端四态走 `.state`，请求本身失败走 `.failed`——
/// 页面对 `.failed` 固定提示「删除失败，请稍后重试」且不重拉快照；对其余非 DELETED 态重拉快照后提示。
public enum FamilyDeleteOutcome: Equatable {
    case state(FamilyDeleteResult)
    case failed

    /// 页面分流：成功 / 被阻断需刷新 / 明确失败
    public var deleted: Bool { self == .state(.deleted) }
}
