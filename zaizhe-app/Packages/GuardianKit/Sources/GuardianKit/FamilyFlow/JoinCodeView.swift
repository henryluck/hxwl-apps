import CoreKit
import GuardianCore
import SwiftUI

/// 输入邀请码页（原型 family.html `join-code`；深链预填码在 appear 时带入）。
public struct JoinCodeView: View {
    @ObservedObject var model: UnjoinedFlowModel
    @ObservedObject var router: AppRouter

    public init(model: UnjoinedFlowModel, router: AppRouter) {
        self.model = model
        self.router = router
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Button {
                router.exitFamilyFlow()
            } label: {
                Label("返回", systemImage: "chevron.left")
                    .font(.system(size: 15))
                    .foregroundColor(GuardianTheme.textSecondary)
            }
            .accessibilityIdentifier("joincode.backButton")
            .padding(.top, 12)

            Text("加入家庭")
                .font(.system(size: 26, weight: .medium))
                .foregroundColor(GuardianTheme.textPrimary)
                .padding(.top, 18)

            VStack(alignment: .leading, spacing: 0) {
                Text("输入邀请码")
                    .font(.system(size: 16, weight: .medium))
                    .foregroundColor(GuardianTheme.textPrimary)
                TextField("输入 6 位邀请码", text: Binding(
                    get: { model.codeInput },
                    set: { model.codeInput = String($0.prefix(InviteCodeParser.inputMaxLength)) }
                ))
                    .keyboardType(.numberPad)
                    .font(.system(size: 18))
                    .foregroundColor(GuardianTheme.textPrimary)
                    .padding(.horizontal, 15)
                    .frame(minHeight: 48)
                    .background(
                        RoundedRectangle(cornerRadius: 14, style: .continuous)
                            .fill(Color(hex: "F6F3FC"))
                            .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous)
                                .stroke(Color(hex: "E1D8F2"), lineWidth: 1))
                    )
                    .accessibilityIdentifier("joincode.input")
                Text(model.codeError ?? " ")
                    .font(.system(size: 13))
                    .foregroundColor(Color(hex: "7A4752"))
                    .frame(minHeight: 20)
                    .padding(.top, 6)
                    .accessibilityIdentifier("joincode.error")
                Button {
                    model.submitCode()
                } label: {
                    Text("继续")
                        .font(.system(size: 16, weight: .medium))
                        .foregroundColor(.white)
                        .frame(maxWidth: .infinity)
                        .frame(minHeight: 44)
                        .background(Capsule().fill(model.codeInput.isEmpty
                                                   ? GuardianTheme.separator : GuardianTheme.primary))
                }
                .disabled(model.codeInput.isEmpty || model.lookingUp)
                .accessibilityIdentifier("joincode.submit")
            }
            .padding(18)
            .background(
                RoundedRectangle(cornerRadius: GuardianTheme.cardCorner, style: .continuous)
                    .fill(GuardianTheme.card)
                    .overlay(RoundedRectangle(cornerRadius: GuardianTheme.cardCorner, style: .continuous)
                        .stroke(Color(hex: "E1D8F2"), lineWidth: 1))
            )
            .padding(.top, 18)

            if let summary = model.lookupSummary {
                Label(summary, systemImage: "checkmark.circle.fill")
                    .font(.system(size: 14, weight: .medium))
                    .foregroundColor(GuardianTheme.textPurple)
                    .padding(.top, 14)
                    .accessibilityIdentifier("joincode.lookupSummary")
            }

            Button {
                model.openScannerEntry()
            } label: {
                HStack(spacing: 13) {
                    // R-48-13(09)：扫码图标改原型内空取景框 outline（inviteLineIcon('scan') 移植件）
                    IconAsset("IconScanViewfinder", size: 19)
                        .foregroundColor(GuardianTheme.primary)
                        .frame(width: 37, height: 37)
                        .background(
                            RoundedRectangle(cornerRadius: 13, style: .continuous)
                                .fill(Color(hex: "F3EFFA"))
                        )
                    VStack(alignment: .leading, spacing: 3) {
                        Text("扫码加入")
                            .font(.system(size: 16, weight: .medium))
                            .foregroundColor(GuardianTheme.textPrimary)
                        // R-fam-12（更正）：原型 family.html:1559 此处为「扫描家人的二维码，或从图片识别」，
                        // 产品不做从图片识别，删去后半句——逐字残余「扫描家人的二维码」（此前计划多写「邀请」二字，已订正）。
                        Text("扫描家人的二维码")
                            .font(.system(size: 13))
                            .foregroundColor(GuardianTheme.textSecondary)
                    }
                    Spacer()
                    Image(systemName: "chevron.right")
                        .font(.system(size: 14))
                        .foregroundColor(Color(hex: "88779F"))
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 12)
                .background(
                    RoundedRectangle(cornerRadius: GuardianTheme.cardCorner, style: .continuous)
                        .fill(GuardianTheme.card)
                        .overlay(RoundedRectangle(cornerRadius: GuardianTheme.cardCorner, style: .continuous)
                            .stroke(Color(hex: "E1D8F2"), lineWidth: 1))
                )
            }
            .padding(.top, 16)
            .accessibilityIdentifier("joincode.scanEntry")
            Spacer()
        }
        .padding(.horizontal, GuardianTheme.hMargin)
        .background(GuardianTheme.background.ignoresSafeArea())
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("joincode.root")
        .onAppear {
            if model.codeInput.isEmpty, let prefill = router.pendingJoinCode {
                model.codeInput = prefill
            }
        }
    }
}
