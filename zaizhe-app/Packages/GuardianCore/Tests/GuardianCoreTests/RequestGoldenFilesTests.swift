import XCTest
@testable import GuardianCore

/// 离线契约联调（Task 46-C）：iOS 生产请求载荷 → 服务端校验。
///
/// 每个端点用**生产请求载荷类型**与 `EncryptedAPIClient.toJSONObject` 实际使用的
/// `JSONEncoder()` 默认配置编码一个代表性请求体，包上传输层明文信封
/// `{"data": …, "token": …}`（即服务端解密后看到的形态；token 用固定占位串），
/// 与黄金文件逐字节比对：`ZAIZHE_UPDATE_GOLDEN=1` 时重新生成（同时写 index.json），
/// 之后每次测试都比对，意外变化即失败。
/// 服务端 `tests/test_client_contract_requests.py` 读同一批文件（`ZAIZHE_APP_ROOT`
/// 指定仓库根）走真实端点做校验。黄金文件取值与服务端校验测试的种子数据对齐：
/// 用户 1=父母/创建者、2=子女、3=第二位父母；邀请码 520131；业务时间参考
/// FIXED_NOW_MS（与服务端夹具导出脚本同一固定假时间）。
final class RequestGoldenFilesTests: XCTestCase {
    // MARK: 黄金目录与更新开关

    /// Tests/GuardianCoreTests/../Fixtures/ServerContract/requests
    private static let requestsDir = URL(fileURLWithPath: (#filePath as NSString)
        .deletingLastPathComponent)
        .appendingPathComponent("..", isDirectory: true)
        .appendingPathComponent("Fixtures", isDirectory: true)
        .appendingPathComponent("ServerContract", isDirectory: true)
        .appendingPathComponent("requests", isDirectory: true)

    private static let updateMode = ProcessInfo.processInfo.environment["ZAIZHE_UPDATE_GOLDEN"] == "1"

    /// 业务时间参考（固定假值：2027-01-15 16:00 北京时间；与服务端夹具导出脚本一致）
    private static let fixedNowMs: Int64 = 1_800_000_000_000
    private static let dayMs: Int64 = 86_400_000
    private static let goldenCode = "520131"
    private static let tokenPlaceholder = "session-token-placeholder"

    // MARK: 黄金条目表（endpoint → 生产载荷；取值与服务端校验测试的种子数据对齐）

    private struct Golden {
        let endpoint: String
        let scenario: String
        let note: String
        let authed: Bool
        let expectOK: Bool
        let expectCode: Int
        let body: () throws -> Any   // 生产编码后的 data（JSONSerialization 对象）
    }

    private func productionData<T: Encodable>(_ body: T) throws -> Any {
        // 与 EncryptedAPIClient.toJSONObject 同配置：JSONEncoder 默认策略 → JSONSerialization 还原
        try JSONSerialization.jsonObject(with: JSONEncoder().encode(body))
    }

    private func goldenTable() -> [Golden] {
        let now = Self.fixedNowMs
        return [
            // —— 家庭业务 ——
            Golden(endpoint: APIEndpoint.familySession, scenario: "ok",
                   note: "Apple 登录：name 为客户端已拼接的字符串（AccountDisplayName 口径）",
                   authed: false, expectOK: true, expectCode: 0,
                   body: { try self.productionData(
                       SessionStartFamilyRequest(identityToken: "apple-identity-token-fixture",
                                                 name: "王小明")) }),
            Golden(endpoint: APIEndpoint.familyBootstrap, scenario: "empty",
                   note: "启动引导：无入参（登录后第一个请求）",
                   authed: true, expectOK: true, expectCode: 0,
                   body: { try self.productionData(EmptyBody()) }),
            Golden(endpoint: APIEndpoint.familyCreate, scenario: "ok",
                   note: "建家：不带 home（生产流程「家」待设置；family name 由服务端取默认）",
                   authed: true, expectOK: true, expectCode: 0,
                   body: { try self.productionData(CreateFamilyRequest(role: "child", home: nil)) }),
            Golden(endpoint: APIEndpoint.familyCreate, scenario: "with_home",
                   note: "建家：带「家」坐标（HomeCoordinate 成对出现）",
                   authed: true, expectOK: true, expectCode: 0,
                   body: { try self.productionData(CreateFamilyRequest(
                       role: "parent", home: HomeCoordinate(lat: 31.23, lng: 121.47))) }),
            Golden(endpoint: APIEndpoint.familyLookup, scenario: "ok",
                   note: "凭邀请码查家庭（公开）",
                   authed: false, expectOK: true, expectCode: 0,
                   body: { try self.productionData(LookupRequest(code: Self.goldenCode)) }),
            Golden(endpoint: APIEndpoint.familyJoin, scenario: "ok",
                   note: "凭邀请码加入（订阅后）",
                   authed: true, expectOK: true, expectCode: 0,
                   body: { try self.productionData(JoinFamilyRequest(code: Self.goldenCode, role: "child")) }),
            Golden(endpoint: APIEndpoint.familyInvite, scenario: "empty",
                   note: "创建者取邀请码：无入参",
                   authed: true, expectOK: true, expectCode: 0,
                   body: { try self.productionData(EmptyBody()) }),
            Golden(endpoint: APIEndpoint.familyUpdate, scenario: "ok",
                   note: "改家庭名（1–12 字）",
                   authed: true, expectOK: true, expectCode: 0,
                   body: { try self.productionData(UpdateFamilyRequest(name: "幸福之家")) }),
            Golden(endpoint: APIEndpoint.familyInactivity, scenario: "ok",
                   note: "久未出门提醒（hours ∈ 8/12/24/36；开关怀消息必须带文案）",
                   authed: true, expectOK: true, expectCode: 0,
                   body: { try self.productionData(InactivitySettingsRequest(
                       enabled: true, hours: 12, sendMessage: true, message: "记得出门走走，注意身体")) }),
            Golden(endpoint: APIEndpoint.familyMembersMe, scenario: "ok",
                   note: "改我的称呼：phone 为 nil（Optional 键缺省 = 不改）",
                   authed: true, expectOK: true, expectCode: 0,
                   body: { try self.productionData(UpdateMeRequest(displayName: "小华", phone: nil)) }),
            Golden(endpoint: APIEndpoint.familyMembersRemove, scenario: "ok",
                   note: "移出成员：目标 userId=2（校验测试里第二位登录的子女）",
                   authed: true, expectOK: true, expectCode: 0,
                   body: { try self.productionData(RemoveMemberRequest(userId: 2)) }),
            Golden(endpoint: APIEndpoint.familyDelete, scenario: "ok",
                   note: "删除家庭（V4.12.5）：familyId=1、expectedVersion=1、幂等键为固定假值",
                   authed: true, expectOK: true, expectCode: 0,
                   body: { try self.productionData(FamilyDeleteRequest(
                       familyId: 1, expectedVersion: 1, idempotencyKey: "golden-delete-key")) }),
            Golden(endpoint: APIEndpoint.familyLeave, scenario: "empty",
                   note: "退出家庭：无入参",
                   authed: true, expectOK: true, expectCode: 0,
                   body: { try self.productionData(EmptyBody()) }),
            Golden(endpoint: APIEndpoint.familyLog, scenario: "page",
                   note: "家庭消息分页：before 为 nil（从头）、limit=10",
                   authed: true, expectOK: true, expectCode: 0,
                   body: { try self.productionData(FamilyLogRequest(before: nil, limit: 10)) }),
            Golden(endpoint: APIEndpoint.familyPlacesSave, scenario: "new",
                   note: "新建地点（radius ∈ 100/200/300/500）",
                   authed: true, expectOK: true, expectCode: 0,
                   body: { try self.productionData(PlaceSaveRequest(
                       id: nil, name: "公园", address: "人民公园东门",
                       lat: 31.24, lng: 121.48, radius: 300)) }),
            Golden(endpoint: APIEndpoint.familyPlacesSave, scenario: "edit_home",
                   note: "编辑「家」：带 id=1；服务端名称/坐标沿用与覆盖口径见 README",
                   authed: true, expectOK: true, expectCode: 0,
                   body: { try self.productionData(PlaceSaveRequest(
                       id: 1, name: "家", address: "幸福小区 3 号楼",
                       lat: 31.2300, lng: 121.4700, radius: 200)) }),
            Golden(endpoint: APIEndpoint.familyPlacesDelete, scenario: "ok",
                   note: "删除地点 id=2（校验测试先保存一个非「家」地点）",
                   authed: true, expectOK: true, expectCode: 0,
                   body: { try self.productionData(PlaceDeleteRequest(id: 2)) }),
            Golden(endpoint: APIEndpoint.locationReport, scenario: "ok",
                   note: "位置上报：北京时间「今天」内的两个点（校验测试冻结业务时间）",
                   authed: true, expectOK: true, expectCode: 0,
                   body: { try self.productionData(LocationReportRequest(points: [
                       ReportPoint(lat: 31.23, lng: 121.47, acc: 20, ts: now - 60_000),
                       ReportPoint(lat: 31.2300, lng: 121.4700, acc: 18, ts: now - 30_000),
                   ])) }),
            Golden(endpoint: APIEndpoint.locationTrack, scenario: "ok",
                   note: "今日轨迹：目标 userId=1（父母成员）",
                   authed: true, expectOK: true, expectCode: 0,
                   body: { try self.productionData(TrackRequest(userId: 1)) }),
            Golden(endpoint: APIEndpoint.feedList, scenario: "ok",
                   note: "首页动态：limit=20（默认 3、最大 100）",
                   authed: true, expectOK: true, expectCode: 0,
                   body: { try self.productionData(FeedListRequest(limit: 20)) }),
            Golden(endpoint: APIEndpoint.activityStats, scenario: "ok",
                   note: "近 7 天概况：目标 userId=1（父母成员）",
                   authed: true, expectOK: true, expectCode: 0,
                   body: { try self.productionData(StatsRequest(userId: 1)) }),
            Golden(endpoint: APIEndpoint.activityHistory, scenario: "ok",
                   note: "历史动态：types 筛选 + 其余游标字段 nil（键缺省）",
                   authed: true, expectOK: true, expectCode: 0,
                   body: { try self.productionData(HistoryRequest(
                       userId: nil, types: ["greet", "peace"], before: nil, limit: 50)) }),
            Golden(endpoint: APIEndpoint.messageSend, scenario: "ok",
                   note: "子女发问候（收件人 userId=1；kind 由服务端按身份定）",
                   authed: true, expectOK: true, expectCode: 0,
                   body: { try self.productionData(MessageSendRequest(toUserId: 1, text: "爸妈我今天一切都好")) }),
            Golden(endpoint: APIEndpoint.messageReply, scenario: "ok",
                   note: "回复问候（messageId=1；校验测试里由收件人回复）",
                   authed: true, expectOK: true, expectCode: 0,
                   body: { try self.productionData(MessageReplyRequest(messageId: 1, text: "好棒，注意休息")) }),
            Golden(endpoint: APIEndpoint.sosSend, scenario: "ok",
                   note: "发起 SOS（父母身份，带位置）",
                   authed: true, expectOK: true, expectCode: 0,
                   body: { try self.productionData(SOSSendRequest(
                       lat: 31.23, lng: 121.47, acc: 15, ts: now - 10_000)) }),
            Golden(endpoint: APIEndpoint.sosSend, scenario: "no_location",
                   note: "发起 SOS（拿不到定位：四个 Optional 全 nil → 键缺省，服务端按无位置处理）",
                   authed: true, expectOK: true, expectCode: 0,
                   body: { try self.productionData(SOSSendRequest(lat: nil, lng: nil, acc: nil, ts: nil)) }),
            Golden(endpoint: APIEndpoint.sosRespond, scenario: "ok",
                   note: "响应 SOS（sosId=1 为校验测试里父母发起的待响应求助）",
                   authed: true, expectOK: true, expectCode: 0,
                   body: { try self.productionData(SOSIdRequest(sosId: 1)) }),
            Golden(endpoint: APIEndpoint.sosGet, scenario: "ok",
                   note: "查看求助（不要求订阅）",
                   authed: true, expectOK: true, expectCode: 0,
                   body: { try self.productionData(SOSIdRequest(sosId: 1)) }),
            Golden(endpoint: APIEndpoint.deviceRegister, scenario: "ok",
                   note: "登记推送令牌（pushEnv ∈ sandbox/production）",
                   authed: true, expectOK: true, expectCode: 0,
                   body: { try self.productionData(DeviceRegisterRequest(
                       pushToken: "push-token-fixture", pushEnv: "sandbox", model: "iPhone15,2",
                       systemVersion: "17.0", appVersion: "1.0.0")) }),

            // —— 天枢代理 ——
            Golden(endpoint: APIEndpoint.sessionStart, scenario: "empty",
                   note: "天枢登录：无入参（userId 由响应回填 adhead）",
                   authed: false, expectOK: true, expectCode: 0,
                   body: { try self.productionData(EmptyBody()) }),
            Golden(endpoint: APIEndpoint.deviceUnion, scenario: "ok",
                   note: "数盟 CDID 上报：数组载荷",
                   authed: false, expectOK: true, expectCode: 0,
                   body: { try self.productionData(
                       [DigitalUnionItem(key: "digital_union_id", val: "fixture-cdid")]) }),
            Golden(endpoint: APIEndpoint.actionReport, scenario: "ok",
                   note: "关键行为回传",
                   authed: false, expectOK: true, expectCode: 0,
                   body: { try self.productionData(BehaviorReportRequest(code: 1, value: 3)) }),
            Golden(endpoint: APIEndpoint.installAttribute, scenario: "ok",
                   note: "安装归因（riskExtras/zgxMap 为 JSONValue；uaWeb/idfa 等 nil 键缺省）",
                   authed: false, expectOK: true, expectCode: 0,
                   body: { try self.productionData(AttributionRequest(
                       idfv: "fixture-idfv-0000", isVpn: false, isSimCardReady: true,
                       riskExtras: ["vpn": false, "sim": true],
                       uaWeb: nil, idfa: nil, idfaDigitalUnion: nil, adsToken: nil, zgxMap: nil)) }),
            Golden(endpoint: APIEndpoint.storeCatalog, scenario: "ok",
                   note: "商品列表（自动续期类）",
                   authed: false, expectOK: true, expectCode: 0,
                   body: { try self.productionData(StoreCatalogRequest(commodityProperty: "TYPE_AUTO_RENEWAL")) }),
            Golden(endpoint: APIEndpoint.storeOrder, scenario: "ok",
                   note: "创建订单（type=3；commoditNum 为天枢约定拼写；identifier=天枢 userId）",
                   authed: false, expectOK: true, expectCode: 0,
                   body: { try self.productionData(StoreOrderRequest(
                       type: 3, commodityId: "guard.week", commoditNum: "1", identifier: 1)) }),
            Golden(endpoint: APIEndpoint.storeVerify, scenario: "ok",
                   note: "验单 V2：已登录 → 会话可选调用带 token（服务端权益记录只认请求体令牌）",
                   authed: true, expectOK: true, expectCode: 0,
                   body: { try self.productionData(StoreVerifyRequest(
                       transactionId: "tx-golden-parent", simulatesAskToBuyInSandbox: true,
                       receiptData: nil, identifier: nil, uuidString: nil, orderId: "order-golden",
                       expiresAtMs: now + 30 * Self.dayMs, productId: "guard.week",
                       originalTransactionId: "tx-golden-origin", environment: "Sandbox")) }),
            Golden(endpoint: APIEndpoint.storeRestore, scenario: "ok",
                   note: "恢复购买：orderInfoList + 权益字段（同验单只用于服务端记录）",
                   authed: true, expectOK: true, expectCode: 0,
                   body: { try self.productionData(StoreRestoreRequest(
                       orderInfoList: [StoreRestoreOrder(transactionId: "tx-golden-restore",
                                                         originTransactionId: "tx-golden-origin")],
                       expiresAtMs: now + 30 * Self.dayMs, productId: "guard.year",
                       originalTransactionId: "tx-golden-origin", environment: "Sandbox")) }),
            Golden(endpoint: APIEndpoint.storeState, scenario: "ok",
                   note: "支付状态上报（服务端补 platform=apple）",
                   authed: false, expectOK: true, expectCode: 0,
                   body: { try self.productionData(StoreStateRequest(
                       orderState: "PAY_SUCCESS", orderId: "order-golden",
                       tranId: "tran-golden", oriTranId: nil, uuidString: nil)) }),
            Golden(endpoint: APIEndpoint.telemetryEvent, scenario: "ok",
                   note: "神策事件（params 为 JSONValue 对象）",
                   authed: false, expectOK: true, expectCode: 0,
                   body: { try self.productionData(TelemetryEventRequest(
                       eventName: "app_start", params: ["from": "cold"])) }),
            Golden(endpoint: APIEndpoint.telemetryProfile, scenario: "ok",
                   note: "神策用户属性",
                   authed: false, expectOK: true, expectCode: 0,
                   body: { try self.productionData(TelemetryProfileRequest(
                       params: ["city": "上海"], create: true)) }),
            Golden(endpoint: APIEndpoint.telemetryEventBatch, scenario: "ok",
                   note: "神策批量事件（线格式 {eventName, offset(毫秒), params}）",
                   authed: false, expectOK: true, expectCode: 0,
                   body: { try self.productionData(TelemetryEventBatchRequest(sensorList: [
                       ["eventName": "app_start", "offset": 0, "params": JSONValue.object([:])],
                   ])) }),
            Golden(endpoint: APIEndpoint.supportFeedback, scenario: "ok",
                   note: "意见反馈：fields 动态键值",
                   authed: false, expectOK: true, expectCode: 0,
                   body: { try self.productionData(FeedbackRequest(
                       fields: ["type": "suggestion", "content": "希望支持夜间模式"],
                       appVersion: "1.0.0", deviceModel: "iPhone", systemVersion: "17.0")) }),
        ]
    }

    // MARK: 编码与比对

    /// 传输层明文信封（服务端解密后看到的形态）：{"data": …, "token": …}。
    private func plaintextPayload(_ golden: Golden) throws -> Data {
        var payload: [String: Any] = ["data": try golden.body()]
        if golden.authed {
            payload["token"] = Self.tokenPlaceholder
        }
        return try JSONSerialization.data(withJSONObject: payload,
                                          options: [.prettyPrinted, .sortedKeys])
    }

    private func goldenURL(_ file: String) -> URL {
        Self.requestsDir.appendingPathComponent(file)
    }

    private func fileStem(_ golden: Golden) -> String {
        golden.endpoint.replacingOccurrences(of: "/api/v1/", with: "")
            .replacingOccurrences(of: "/", with: "_")
    }

    func testRequestGoldenFiles() throws {
        try FileManager.default.createDirectory(at: Self.requestsDir, withIntermediateDirectories: true)
        for golden in goldenTable() {
            let payload = try plaintextPayload(golden)
            let file = "\(fileStem(golden))__\(golden.scenario).json"
            let url = goldenURL(file)
            if Self.updateMode {
                try payload.write(to: url)
                continue
            }
            let existing = try Data(contentsOf: url)
            XCTAssertEqual(existing, payload,
                           "\(file) 与黄金文件不一致：生产请求编码意外变化（若为契约更新，" +
                           "用 ZAIZHE_UPDATE_GOLDEN=1 重新生成并同步服务端校验测试）")
        }
        if Self.updateMode {
            let entries: [[String: Any]] = try goldenTable().map { golden in
                ["endpoint": golden.endpoint, "file": "\(fileStem(golden))__\(golden.scenario).json",
                 "scenario": golden.scenario, "note": golden.note,
                 "expect": ["ok": golden.expectOK, "code": golden.expectCode]]
            }
            let index = try JSONSerialization.data(
                withJSONObject: ["transport": "明文信封 {\"data\": …, \"token\": …}（加密前、服务端解密后的形态）",
                                 "token": Self.tokenPlaceholder,
                                 "entries": entries],
                options: [.prettyPrinted, .sortedKeys])
            try index.write(to: goldenURL("index.json"))
        } else {
            // index.json 与黄金文件同批生成：存在即可（服务端校验测试按它索引）
            _ = try Data(contentsOf: goldenURL("index.json"))
        }
    }
}
