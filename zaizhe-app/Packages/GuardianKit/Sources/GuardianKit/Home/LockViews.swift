import GuardianCore
import SwiftUI

/// 区块锁态遮罩（原型 v43-lock-block：内容轻模糊 + 半透明遮罩 + 锁标 + 提示 chip）。
/// 已订阅时直接渲染内容（不包遮罩）——`LockPolicy` 是唯一判据。
/// 同一区块在原型里有第二种遮罩文案时（child_contact 的日常快捷联系卡），用 `maskText`
/// 覆盖默认文案；不传则用 `LockPolicy.maskText`（Task 34 修复轮 I-3）。
public struct LockBlockView<Content: View>: View {
    let lock: LockBlock
    let status: SubscriptionStatus
    let role: FamilyRole
    let maskTextOverride: String?
    let onTap: () -> Void
    let content: Content

    public init(lock: LockBlock, status: SubscriptionStatus, role: FamilyRole,
                maskText overrideText: String? = nil,
                onTap: @escaping () -> Void, @ViewBuilder content: () -> Content) {
        self.lock = lock
        self.status = status
        self.role = role
        self.maskTextOverride = overrideText
        self.onTap = onTap
        self.content = content()
    }

    private var isLocked: Bool { LockPolicy.isLocked(lock, status: status) }
    /// 遮罩提示（覆盖文案优先；无覆盖走 LockPolicy）
    private var lockMaskText: String {
        maskTextOverride ?? LockPolicy.maskText(lock, status: status, role: role)
    }

    public var body: some View {
        if isLocked {
            ZStack {
                content
                    .blur(radius: 1.5)
                    .opacity(0.8)
                    .allowsHitTesting(false)
                VStack(spacing: 7) {
                    // 白圆钮内为紫色**描边**挂锁（原型 child.html:1600 一带；r3 B 级「锁标
                    // 实心 vs 描边」）——沿用 08 页锁态移植的 IconLockOutline 线稿素材
                    IconAsset("IconLockOutline", size: 20)
                        .foregroundColor(status == .expired ? GuardianTheme.sosRed : GuardianTheme.primary)
                        .frame(width: 40, height: 40)
                        .background(Circle().fill(GuardianTheme.card))
                        .shadow(color: .black.opacity(0.12), radius: 8, y: 3)
                    Text(lockMaskText)
                        .font(.system(size: 12.5, weight: .medium))
                        .foregroundColor(status == .expired
                                         ? Color(hex: "B83232")    // 原型色，无对应令牌
                                         : Color(hex: "2C2440"))   // 原型色，无对应令牌
                        .padding(.horizontal, 12)
                        .padding(.vertical, 4)
                        .background(
                            Capsule().fill(GuardianTheme.card.opacity(0.9))
                                .shadow(color: .black.opacity(0.06), radius: 4, y: 2)
                        )
                }
            }
            .contentShape(Rectangle())
            .onTapGesture(perform: onTap)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(lockMaskText)
            .accessibilityAddTraits(.isButton)
            .accessibilityIdentifier("lock.\(lock.rawValue)")
        } else {
            content
        }
    }
}

/// 底部悬浮解锁条（原型 v43-bottom-cta；过期态红色）
public struct BottomUnlockBar: View {
    let status: SubscriptionStatus
    let onTap: () -> Void

    public init(status: SubscriptionStatus, onTap: @escaping () -> Void) {
        self.status = status
        self.onTap = onTap
    }

    public var body: some View {
        Button(action: onTap) {
            Text(LockPolicy.bottomButtonText(status: status))
                .font(.system(size: 15, weight: .semibold))
                .foregroundColor(.white)
                .frame(maxWidth: .infinity)
                .frame(minHeight: 46)
                .background(Capsule().fill(status == .expired ? GuardianTheme.sosRed : GuardianTheme.primary))
                .shadow(color: .black.opacity(0.18), radius: 10, y: 4)
        }
        .padding(.horizontal, GuardianTheme.hMargin)
        .padding(.bottom, 10)
        .accessibilityIdentifier("lock.bottomCta")
    }
}
