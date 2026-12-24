import Capabilities
import Combine
import GuardianCore
import Foundation

/// SOS 详情模型（Task 41）：`sos/get` 不要求订阅（README）；响应需订阅且非发起人。
/// 9020 → 拉订阅页（.sosResponse），购买成功/关闭都回本弹窗（reopenSOS 续接）后需再点一次响应；
/// 9027（SOS 已不是待响应）→ 刷新详情并展示服务端原文。
@MainActor
public final class SOSDetailModel: ObservableObject {
    @Published public private(set) var item: SOSItem?
    @Published public private(set) var loadFailed = false
    @Published public private(set) var responding = false      // 响应请求进行中
    @Published public private(set) var errorText = ""
    /// 求助位置的文字地址（高德逆地理；拿不到为 nil，页面只显示坐标时间）
    @Published public private(set) var addressText: String?

    public let sosId: Int
    let familyService: FamilyService   // 同模块 View 用于拼头像绝对 URL
    private let mapService: any MapService
    /// 权益读取（模型侧不做本地裁决——响应资格以服务端为准；保留注入以便后续扩展）
    private let entitlement: any EntitlementReading
    private let router: AppRouter

    public init(familyService: FamilyService, entitlement: any EntitlementReading,
                mapService: any MapService, sosId: Int, router: AppRouter) {
        self.familyService = familyService
        self.mapService = mapService
        self.entitlement = entitlement
        self.sosId = sosId
        self.router = router
    }

    /// 发起人成员（快照查；「打电话」与警示层共用）
    public var senderMember: Member? {
        guard let userId = item?.userId,
              let snapshot = familyService.snapshot else { return nil }
        return SnapshotQueries.member(userId: userId, in: snapshot)
    }

    /// 拉取详情（打开时与 9027 后刷新；弹窗期间不轮询——状态以响应动作后的刷新为准，
    /// 待响应态的全局横幅由首页/动态页轮询驱动）
    public func refresh() async {
        do {
            item = try await familyService.getSOS(sosId: sosId)
            loadFailed = false
            await resolveAddress()
        } catch {
            loadFailed = true
        }
    }

    /// 逆地理把经纬度翻成地址文字（测试反馈 12.23 row=14：SOS 弹窗要展示地址）。
    /// 只在位置变化时查一次；失败静默（地图与时间仍在，不阻塞）。
    private func resolveAddress() async {
        guard let item, item.hasLocation, let lat = item.lat, let lng = item.lng,
              mapService.isAvailable, addressText == nil else { return }
        if let g = try? await mapService.reGeocode(latitude: lat, longitude: lng),
           !g.formattedAddress.isEmpty {
            addressText = g.formattedAddress
        }
    }

    /// 「我来响应」：非发起人 ∧ 待响应 ∧ 未订阅 → 订阅页（spec §5.4：回到原弹窗需再点一次）。
    public func respond() async {
        guard let item, item.canRespond, !responding else { return }
        responding = true
        defer { responding = false }
        do {
            let updated = try await familyService.respondSOS(sosId: sosId)
            self.item = updated
            errorText = ""
            router.notifySOSStateChanged()   // row=24：首页/动态页立即刷新待响应状态
            router.showToast("已响应\(updated.userName)的求助")   // 自拟（原型「已模拟响应…」为审核文案）
        } catch let error as APIError where error.isSubscriptionRequired {
            // 设备无有效权益 → 拉订阅页（契约 §5；服务端 message 兜底展示）
            errorText = error.message
            router.presentPaywall(source: .sosResponse(sosId: sosId))
        } catch let error as APIError where error.isSOSNotPending {
            errorText = error.message   // 「这条求助已响应」（服务端原文）
            await refresh()
        } catch let error as APIError {
            errorText = error.message
        } catch {
            errorText = "网络不给力，请稍后重试"   // 自拟（与 ParentHomeView.fireSOS 同文案）
        }
    }

    /// 「打电话」：先登记「弹层关闭后拨号」再关详情弹层——拨号/无号码弹层由壳层在
    /// `.sheet` 的 onDismiss 消费登记后呈现（R-fam-16/17：弹层 → 弹层不在同一事务里
    /// 把 presentedSheet 从 A 换成 B）。发起人无号码时 DialCenter 走 noPhone 弹层；
    /// R-rt-10：SOS 详情是 child 上下文（child.html:1917），样式传 .child。
    public func callSender() {
        let member = senderMember
        router.performAfterDismiss(.dial(memberName: member?.displayTitle ?? item?.userName ?? "家人",
                                         phone: member?.phone ?? "",
                                         style: .child))
        router.dismissSheet()
    }
}
