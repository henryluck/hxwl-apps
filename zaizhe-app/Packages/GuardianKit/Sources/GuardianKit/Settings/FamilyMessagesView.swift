import Capabilities
import CoreKit
import GuardianCore
import SwiftUI

/// 家庭消息（原型 messages：成员加入、退出与家庭设置变动；before 游标分页）。
public struct FamilyMessagesView: View {
    @ObservedObject var router: AppRouter
    private let familyService: FamilyService

    @State private var items: [FamilyLogItem] = []
    @State private var loading = false
    @State private var reachedEnd = false

    public init(familyService: FamilyService, router: AppRouter) {
        self.familyService = familyService
        self.router = router
    }

    public var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                Text("成员加入、退出与家庭设置变动")
                    .font(.system(size: 12.5))
                    .foregroundColor(GuardianTheme.textSecondary)
                VStack(spacing: 0) {
                    if items.isEmpty && !loading {
                        Text("暂无家庭消息")
                            .font(.system(size: 14))
                            .foregroundColor(Color(hex: "777183"))
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 40)
                    }
                    ForEach(Array(items.enumerated()), id: \.element.id) { index, item in
                        HStack(alignment: .top, spacing: 12) {
                            Image(systemName: "house")
                                .font(.system(size: 16))
                                .foregroundColor(GuardianTheme.primary)
                                .frame(width: 34, height: 34)
                                .background(
                                    RoundedRectangle(cornerRadius: 12).fill(GuardianTheme.lightPurple)
                                )
                            VStack(alignment: .leading, spacing: 4) {
                                Text(item.title)
                                    .font(.system(size: 15, weight: .medium))
                                    .foregroundColor(GuardianTheme.textPrimary)
                                Text(detailText(item))
                                    .font(.system(size: 13))
                                    .foregroundColor(GuardianTheme.textSecondary)
                            }
                            Spacer()
                        }
                        .padding(.vertical, 15)
                        if index < items.count - 1 {
                            Rectangle().fill(Color(hex: "EEE9F4")).frame(height: 1)
                        }
                    }
                }
                .padding(.horizontal, 15)
                .background(
                    RoundedRectangle(cornerRadius: GuardianTheme.cardCorner, style: .continuous)
                        .fill(GuardianTheme.card)
                        .overlay(RoundedRectangle(cornerRadius: GuardianTheme.cardCorner, style: .continuous)
                            .stroke(Color(hex: "E1D8F2"), lineWidth: 1))
                )
                if !reachedEnd && !items.isEmpty {
                    Button {
                        Task { await loadMore() }
                    } label: {
                        Text(loading ? "加载中…" : "加载更早的消息")
                            .font(.system(size: 14))
                            .foregroundColor(GuardianTheme.textPurple)
                    }
                    .disabled(loading)
                    .frame(maxWidth: .infinity)
                    .accessibilityIdentifier("messages.loadMore")
                }
            }
            .padding(.horizontal, GuardianTheme.hMargin)
            .padding(.top, 8)
            .padding(.bottom, 24)
        }
        .background(GuardianTheme.background.ignoresSafeArea())
        .navigationTitle("家庭消息")
        .navigationBarTitleDisplayMode(.inline)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("messages.root")
        .task {
            if items.isEmpty { await loadMore() }
        }
    }

    /// 详情行：detail + 「 · HH:mm」（原型 `detail + ' · ' + clock`）
    private func detailText(_ item: FamilyLogItem) -> String {
        "\(item.detail) · \(TimeText.clock(item.createdAt))"
    }

    /// 首页 / 下一页（before = 已加载最旧 createdAt；页满 50 才续拉）
    private func loadMore() async {
        guard !loading, !reachedEnd else { return }
        loading = true
        defer { loading = false }
        do {
            let page = try await familyService.familyLog(before: FamilyLogPaging.nextBefore(items),
                                                         limit: FamilyLogPaging.pageSize)
            items = FamilyLogPaging.merge(items, page: page)
            reachedEnd = !FamilyLogPaging.hasMore(pageCount: page.count)
        } catch is CancellationError {
            return   // Minor-8：页面快速返回取消任务不算失败（Home/HomeFeedModel 同款口径）
        } catch let error as URLError where error.code == .cancelled {
            return   // URLSession 取消抛 URLError.cancelled（非 CancellationError），同口径不计失败
        } catch let error as APIError {
            router.showToast(error.message)
        } catch {
            router.showToast("网络不给力，请稍后重试")   // 自拟
        }
    }
}
