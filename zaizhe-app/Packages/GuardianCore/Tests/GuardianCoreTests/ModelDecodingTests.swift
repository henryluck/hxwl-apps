import XCTest
@testable import GuardianCore

/// 解码夹具取自服务端真实载荷形状（tests/family_helpers.py 与各 test_family_*.py）。
/// 「缺省字段容忍」：README「客户端对接注意」里的可选键（canReply、latest、placeName、greetReplied 等）。
final class ModelDecodingTests: XCTestCase {
    private func decode<T: Decodable>(_ type: T.Type, _ json: String) throws -> T {
        try JSONDecoder().decode(type, from: Data(json.utf8))
    }

    // MARK: 用户与权益

    func testUserDecodes() throws {
        let user = try decode(User.self, #"{"id":1,"displayName":"小明","phone":"","createdAt":1000000}"#)
        XCTAssertEqual(user, User(id: 1, displayName: "小明", phone: "", createdAt: 1_000_000))
    }

    func testEntitlementStatesDecode() throws {
        XCTAssertEqual(try decode(EntitlementState.self,
            #"{"state":"none","expiresAt":0,"productId":""}"#).state, "none")
        XCTAssertEqual(try decode(EntitlementState.self,
            #"{"state":"active","expiresAt":1700600000000,"productId":"com.hxwl.zaizem.guard.week"}"#).state, "active")
        XCTAssertEqual(try decode(EntitlementState.self,
            #"{"state":"expired","expiresAt":1000000,"productId":"com.hxwl.zaizem.guard.year"}"#).state, "expired")
    }

    // MARK: 家庭快照（families.snapshot 形状）

    func testFamilySnapshotDecodes() throws {
        let json = """
        {"serverTime":1700000000000,
         "me":{"id":1,"displayName":"小明","phone":"","createdAt":1000000},
         "family":{"id":1,"name":"我的家庭","inviteCode":"123456","memberCount":2,"isOwner":true,
                   "myRole":"child","createdAt":1000000,
                   "inactivity":{"enabled":true,"hours":12,"sendMessage":true,"message":"出门走走吧"}},
         "places":[{"id":1,"name":"家","address":"","lat":31.23,"lng":121.47,"radius":200,"isHome":true}],
         "members":[
           {"userId":1,"displayName":"小明","phone":"","role":"child","joinedAt":1000000,
            "isOwner":true,"isSelf":true,"latest":null},
           {"userId":2,"displayName":"妈妈","phone":"13800000000","role":"parent","joinedAt":1000002,
            "isOwner":false,"isSelf":false,
            "latest":{"lat":31.2301,"lng":121.47,"accuracy":10.5,"ts":1700000000000,"insidePlaceIds":[1]}}]}
        """
        let snap = try decode(FamilySnapshot.self, json)
        XCTAssertEqual(snap.family.memberCount, 2)
        XCTAssertEqual(snap.family.inviteCode, "123456")
        XCTAssertEqual(snap.family.inactivity.hours, 12)
        XCTAssertEqual(snap.places.first?.isHome, true)
        XCTAssertNil(snap.members[0].latest, "子女成员无最新位置")
        XCTAssertEqual(snap.members[1].latest?.insidePlaceIds, [1])
    }

    // MARK: SOS（hasLocation=false 时 lat/lng/acc 为 null、locationAt=0——README 注意项）

    func testSOSWithLocation() throws {
        let sos = try decode(SOSItem.self, """
        {"id":5,"userId":2,"userName":"妈妈","lat":31.2301,"lng":121.47,"acc":10.5,
         "locationAt":1700000000000,"hasLocation":true,"state":"pending","createdAt":1700000000000,
         "responderId":null,"responderName":null,"respondedAt":0,"isSelf":false,"canRespond":true}
        """)
        XCTAssertEqual(sos.lat, 31.2301)
        XCTAssertTrue(sos.canRespond)
        XCTAssertNil(sos.responderId)
    }

    func testSOSWithoutLocation() throws {
        let sos = try decode(SOSItem.self, """
        {"id":6,"userId":2,"userName":"妈妈","lat":null,"lng":null,"acc":null,
         "locationAt":0,"hasLocation":false,"state":"responded","createdAt":1700000000000,
         "responderId":1,"responderName":"小明","respondedAt":1700000000001,"isSelf":true,"canRespond":false}
        """)
        XCTAssertNil(sos.lat)
        XCTAssertNil(sos.acc)
        XCTAssertEqual(sos.locationAt, 0)
        XCTAssertFalse(sos.hasLocation)
        XCTAssertEqual(sos.responderName, "小明")
    }

    // MARK: 动态五类条目（feed.compose 形状）

    func testFeedPlaceItem() throws {
        let item = try decode(FeedItem.self, """
        {"id":"evt-1","refId":1,"kind":"place","at":1700000000000,"updatedAt":1700000000000,
         "whoId":2,"whoName":"妈妈","isSelf":false,"text":"已离开 家",
         "place":{"placeId":1,"placeName":"家","action":"out","isHome":true},"state":""}
        """)
        XCTAssertEqual(item.place?.action, "out")
        XCTAssertEqual(item.place?.isHome, true)
        XCTAssertEqual(item.state, "")
        XCTAssertNil(item.messageId)
    }

    func testFeedGreetItem() throws {
        let item = try decode(FeedItem.self, """
        {"id":"msg-3","refId":3,"kind":"greet","at":1700000000000,"updatedAt":1700000000001,
         "whoId":1,"whoName":"小明","isSelf":true,"text":"向妈妈发了问候：记得吃药",
         "messageId":3,"body":"记得吃药","replied":false,"canReply":false,"state":"等待回复"}
        """)
        XCTAssertEqual(item.canReply, false)
        XCTAssertEqual(item.state, "等待回复")
    }

    func testFeedPeaceItemHasNoCanReply() throws {
        let item = try decode(FeedItem.self, """
        {"id":"msg-4","refId":4,"kind":"peace","at":1700000000000,"updatedAt":1700000000000,
         "whoId":2,"whoName":"妈妈","isSelf":false,"text":"妈妈发来报平安：今天挺好的",
         "messageId":4,"body":"今天挺好的","replied":true,"state":"已回复"}
        """)
        XCTAssertNil(item.canReply, "报平安条目没有 canReply 字段（README 注意项）")
        XCTAssertEqual(item.replied, true)
    }

    func testFeedInactivityItemWithCare() throws {
        let item = try decode(FeedItem.self, """
        {"id":"evt-9","refId":9,"kind":"inactivity","at":1700000000000,"updatedAt":1700000000000,
         "whoId":2,"whoName":"妈妈","isSelf":false,"text":"妈妈近 12 小时未记录到外出","hours":12,
         "careMessageId":7,"careBody":"今天挺好的","state":"已自动发送关怀消息 · 等待回复"}
        """)
        XCTAssertEqual(item.hours, 12)
        XCTAssertEqual(item.careMessageId, 7)
        XCTAssertEqual(item.careBody, "今天挺好的")
    }

    func testFeedSOSItem() throws {
        let item = try decode(FeedItem.self, """
        {"id":"sos-5","refId":5,"kind":"sos","at":1700000000000,"updatedAt":1700000000000,
         "whoId":2,"whoName":"妈妈","isSelf":false,"text":"妈妈发起了 SOS 求助",
         "sosId":5,"sosState":"pending","hasLocation":true,"canRespond":true,"state":"待响应"}
        """)
        XCTAssertEqual(item.sosId, 5)
        XCTAssertEqual(item.sosState, "pending")
        XCTAssertEqual(item.hasLocation, true)
    }

    func testFeedListResultPendingSosIsIntArray() throws {
        let result = try decode(FeedListResult.self, """
        {"items":[],"pendingSos":[5,6],"serverTime":1700000000000}
        """)
        XCTAssertEqual(result.pendingSos, [5, 6], "feed/list 的 pendingSos 是 sosId 整数数组（README 注意项）")
    }

    func testHistoryGroups() throws {
        let result = try decode(HistoryResult.self, """
        {"groups":[{"date":"2026-12-19","label":"今天","items":[
            {"id":"msg-3","refId":3,"kind":"greet","at":1700000000000,"updatedAt":1700000000001,
             "whoId":1,"whoName":"小明","isSelf":true,"text":"向妈妈发了问候：记得吃药",
             "messageId":3,"body":"记得吃药","replied":false,"canReply":false,"state":"等待回复"}]}],
         "serverTime":1700000000000}
        """)
        XCTAssertEqual(result.groups.first?.label, "今天")
        XCTAssertEqual(result.groups.first?.items.count, 1)
    }

    func testStatsResultGreetRepliedToleratesNull() throws {
        let result = try decode(StatsResult.self, """
        {"range":{"startMs":1700000000000,"endMs":1700600000000,"label":"12.13 – 12.19"},
         "metrics":{"peaceDays":1,"outingDays":3,"greetSent":2,"greetReplied":1},
         "daily":[{"date":"2026-12-13","label":"12月13日","peaceCount":0},
                  {"date":"2026-12-19","label":"今天","peaceCount":1}],
         "serverTime":1700000000000}
        """)
        XCTAssertEqual(result.metrics.greetReplied, 1)
        XCTAssertEqual(result.range.label, "12.13 – 12.19")
        let none = try decode(StatsResult.self, """
        {"range":{"startMs":0,"endMs":0,"label":""},
         "metrics":{"peaceDays":0,"outingDays":0,"greetSent":0,"greetReplied":null},
         "daily":[],"serverTime":0}
        """)
        XCTAssertNil(none.metrics.greetReplied, "从没收到过问候时 greetReplied 为 null（README 注意项）")
    }

    // MARK: 轨迹（30 分钟间隔分段；latest.placeName 空串；latest 可 null）

    func testTrackResultSegments() throws {
        let result = try decode(TrackResult.self, """
        {"latest":{"lat":31.2301,"lng":121.47,"acc":10.5,"ts":1700003660000,"placeName":"家"},
         "points":[{"ts":1700000000000,"lat":31.2301,"lng":121.47,"acc":10.5},
                   {"ts":1700001740000,"lat":31.2302,"lng":121.4701,"acc":12.0},
                   {"ts":1700003660000,"lat":31.2303,"lng":121.4702,"acc":15.0}],
         "segments":[[{"ts":1700000000000,"lat":31.2301,"lng":121.47,"acc":10.5},
                      {"ts":1700001740000,"lat":31.2302,"lng":121.4701,"acc":12.0}],
                     [{"ts":1700003660000,"lat":31.2303,"lng":121.4702,"acc":15.0}]],
         "serverTime":1700003660000}
        """)
        XCTAssertEqual(result.points.count, 3)
        XCTAssertEqual(result.segments.map(\.count), [2, 1], "相邻点间隔超过 30 分钟即分段")
        XCTAssertEqual(result.latest?.placeName, "家")
    }

    func testTrackLatestPlaceNameEmptyOutsideFences() throws {
        let result = try decode(TrackResult.self, """
        {"latest":{"lat":31.5,"lng":121.9,"acc":20.0,"ts":1700000000000,"placeName":""},
         "points":[],"segments":[],"serverTime":1700000000000}
        """)
        XCTAssertEqual(result.latest?.placeName, "", "所有围栏之外为空串（README 注意项）")
    }

    func testTrackLatestNullWhenNoReport() throws {
        let result = try decode(TrackResult.self, #"{"latest":null,"points":[],"segments":[],"serverTime":1700000000000}"#)
        XCTAssertNil(result.latest)
    }

    // MARK: 轨迹 V4.12.3（sections / strokes / breaks；旧服务端不带 → 空）

    func testTrackResultDecodesV4123Projection() throws {
        let result = try decode(TrackResult.self, """
        {"latest":null,
         "points":[{"ts":1700000000000,"lat":31.0,"lng":121.0,"acc":5},
                   {"ts":1700000600000,"lat":31.0003,"lng":121.0,"acc":5},
                   {"ts":1700001200000,"lat":31.0,"lng":121.0,"acc":5}],
         "segments":[[{"ts":1700000000000,"lat":31.0,"lng":121.0,"acc":5},
                      {"ts":1700000600000,"lat":31.0003,"lng":121.0,"acc":5},
                      {"ts":1700001200000,"lat":31.0,"lng":121.0,"acc":5}]],
         "serverTime":1700001300000,
         "sections":[{"kind":"move","start":1700000000000,"end":1700001200000,
                      "durationMs":1200000,"anchorTs":null,"anchorLat":null,"anchorLng":null,"pointCount":3}],
         "strokes":[{"from":1700000000000,"to":1700000600000,"level":1,"stroke":"#B09ADE","width":3,
                     "fromLat":31.0,"fromLng":121.0,"toLat":31.0003,"toLng":121.0},
                    {"from":1700000600000,"to":1700001200000,"level":2,"stroke":"#9276CE","width":3,
                     "fromLat":31.0003,"fromLng":121.0,"toLat":31.0,"toLng":121.0}],
         "breaks":[],"rejected":0,"stops":[]}
        """)
        XCTAssertEqual(result.sections.count, 1)
        XCTAssertEqual(result.sections[0].kind, .move)
        XCTAssertEqual(result.sections[0].durationMs, 1_200_000)
        XCTAssertNil(result.sections[0].anchorLat)
        XCTAssertEqual(result.strokes.map(\.level), [.first, .second])
        XCTAssertEqual(result.strokes[0].level.colorHex, "B09ADE")
        XCTAssertEqual(result.breaks, [])
    }

    func testTrackResultObservationHasNilDuration() throws {
        let result = try decode(TrackResult.self, """
        {"latest":null,"points":[],"segments":[],"serverTime":1,
         "sections":[{"kind":"observation","start":1,"end":2,"durationMs":null,
                      "anchorTs":1,"anchorLat":31.0,"anchorLng":121.0,"pointCount":1}]}
        """)
        XCTAssertEqual(result.sections[0].kind, .observation)
        XCTAssertNil(result.sections[0].durationMs)
        XCTAssertEqual(result.sections[0].anchorLat, 31.0)
    }

    func testTrackResultLegacyServerWithoutV4123Fields() throws {
        let result = try decode(TrackResult.self, #"{"latest":null,"points":[],"segments":[],"serverTime":1}"#)
        XCTAssertTrue(result.sections.isEmpty)
        XCTAssertTrue(result.strokes.isEmpty)
        XCTAssertTrue(result.breaks.isEmpty)
    }

    func testTrackBreakReasonsDecode() throws {
        let json = """
        {"latest":null,"points":[],"segments":[],"serverTime":1,
         "breaks":[{"from":1,"to":2,"reason":"interrupted"},{"from":3,"to":4,"reason":"gap"},
                   {"from":5,"to":6,"reason":"unconfirmed"},{"from":7,"to":8,"reason":"outsideAnchor"}]}
        """
        let result = try decode(TrackResult.self, json)
        XCTAssertEqual(result.breaks.map(\.reason), [.interrupted, .gap, .unconfirmed, .outsideAnchor])
    }

    // MARK: 消息

    func testMessageDecodes() throws {
        let message = try decode(Message.self, """
        {"id":1,"kind":"peace","senderId":2,"recipientId":1,"body":"天凉注意添衣",
         "origin":"manual","reply":"吃过啦","repliedAt":12,"createdAt":1000000,"canReply":false}
        """)
        XCTAssertEqual(message.kind, "peace")
        XCTAssertEqual(message.reply, "吃过啦")
    }

    func testMessageToleratesMissingCanReply() throws {
        let message = try decode(Message.self, """
        {"id":2,"kind":"greet","senderId":1,"recipientId":2,"body":"记得吃药",
         "origin":"manual","reply":"","repliedAt":0,"createdAt":1000000}
        """)
        XCTAssertNil(message.canReply)
    }

    // MARK: 家庭消息 / lookup / invite / 位置上报

    func testFamilyLogItemDecodes() throws {
        let item = try decode(FamilyLogItem.self,
            #"{"id":1,"title":"创建了「我的家庭」","detail":"家庭已建立","createdAt":1000000}"#)
        XCTAssertEqual(item.title, "创建了「我的家庭」")
    }

    func testSmallResultsDecode() throws {
        XCTAssertEqual(try decode(LookupResult.self,
            #"{"familyName":"幸福一家","memberCount":3}"#).memberCount, 3)
        XCTAssertEqual(try decode(InviteResult.self,
            #"{"code":"123456","memberCount":2}"#).code, "123456")
        XCTAssertEqual(try decode(LocationReportResult.self, #"{"accepted":2}"#).accepted, 2)
    }

    // MARK: bootstrap（未加入家庭：snapshot null、pendingSos 空数组）

    func testBootstrapWithoutFamily() throws {
        let boot = try decode(BootstrapResult.self, """
        {"user":{"id":1,"displayName":"小明","phone":"","createdAt":1000000},
         "snapshot":null,"pendingSos":[],
         "entitlement":{"state":"none","expiresAt":0,"productId":""}}
        """)
        XCTAssertNil(boot.snapshot)
        XCTAssertTrue(boot.pendingSos.isEmpty)
        XCTAssertEqual(boot.entitlement.state, "none")
    }

    // MARK: 天枢代理结果

    func testProxyResultsDecode() throws {
        let login = try decode(SessionStartResult.self, """
        {"userId":100,"newUser":true,"accessToken":"tok","prdId":"1","tongdunTimeout":300}
        """)
        XCTAssertEqual(login.userId, 100)
        let attr = try decode(AttributionResult.self, """
        {"activityChannel":61,"isNatureChannel":false,"marketingPlatform":"juliang",
         "isAttributionSuccess":true,"city":"上海","province":"上海","customizeCodeList":[10030,10029,10]}
        """)
        XCTAssertEqual(attr.customizeCodeList, [10030, 10029, 10])
        let products = try decode(StoreProductsResult.self, """
        {"purchaseCommodities":[{"commodityId":"c1","iosProductId":"com.hxwl.zaizem.guard.week",
                                 "commodityProperty":"TYPE_AUTO_RENEWAL","unitPrice":18.0}]}
        """)
        XCTAssertEqual(products.purchaseCommodities?.first?.iosProductId, "com.hxwl.zaizem.guard.week")
        XCTAssertEqual(try decode(CreateOrderResult.self, #"{"orderId":"ord-1"}"#).orderId, "ord-1")
        XCTAssertEqual(try decode(FeedbackResult.self, #"{"id":42}"#).id, 42)
    }

    // MARK: - V4.12.2 成员资料字段（昵称 / 系统头像 / 回复模板）

    func testMemberDecodesNicknameAndSystemAvatar() throws {
        let m = try decode(Member.self, #"{"userId":1,"displayName":"小明","phone":"","avatarUrl":"","role":"child","joinedAt":1,"isOwner":true,"isSelf":true,"latest":null,"nickname":"用户A2D34","nicknameRevision":1,"avatarId":"family_son_02","avatarGroup":"son","avatarSource":"catalog","placeholderSlot":0}"#)
        XCTAssertEqual(m.displayTitle, "用户A2D34")  // 家庭昵称优先
        XCTAssertEqual(m.nicknameRevision, 1)
        XCTAssertEqual(m.avatarId, "family_son_02")
        XCTAssertEqual(m.avatarSource, "catalog")
    }

    func testMemberToleratesMissingNicknameAndAvatar() throws {
        // 旧服务端：没有昵称 / 系统头像字段 → displayTitle 回落 displayName，头像走旧插画
        let m = try decode(Member.self, #"{"userId":1,"displayName":"小明","phone":"","avatarUrl":"","role":"child","joinedAt":1,"isOwner":true,"isSelf":true,"latest":null}"#)
        XCTAssertEqual(m.displayTitle, "小明")
        XCTAssertNil(m.nickname)
        XCTAssertNil(m.avatarId)
        XCTAssertEqual(m.placeholderSlot, nil)
    }

    func testMemberPlaceholderSlotDecodes() throws {
        let m = try decode(Member.self, #"{"userId":1,"displayName":"妈妈","phone":"","avatarUrl":"","role":"parent","joinedAt":1,"isOwner":false,"isSelf":false,"latest":null,"nickname":"妈妈","nicknameRevision":2,"avatarId":null,"avatarGroup":null,"avatarSource":"placeholder","placeholderSlot":3}"#)
        XCTAssertEqual(m.avatarSource, "placeholder")
        XCTAssertEqual(m.placeholderSlot, 3)
        XCTAssertNil(m.avatarId)
    }

    func testUserMeCarriesNicknameAndAvatar() throws {
        let u = try decode(User.self, #"{"id":7,"displayName":"小明","phone":"","avatarUrl":"","createdAt":1,"nickname":"大宝","nicknameRevision":2,"avatarId":"family_son_01","avatarGroup":"son","avatarSource":"catalog","placeholderSlot":0}"#)
        XCTAssertEqual(u.displayTitle, "大宝")
        XCTAssertEqual(u.avatarId, "family_son_01")
        XCTAssertEqual(u.nicknameRevision, 2)
    }

    func testSOSItemDecodesSystemAvatar() throws {
        let s = try decode(SOSItem.self, #"{"id":1,"userId":2,"userName":"妈妈","lat":null,"lng":null,"acc":null,"locationAt":0,"hasLocation":false,"state":"pending","createdAt":1,"responderId":null,"responderName":null,"respondedAt":0,"isSelf":false,"canRespond":true,"userAvatarUrl":"","userAvatarId":"family_mother_03","userPlaceholderSlot":0}"#)
        XCTAssertEqual(s.userAvatarId, "family_mother_03")
    }

    func testFeedItemDecodesAvatarIdTemplateAndCareFlags() throws {
        let f = try decode(FeedItem.self, #"{"id":"msg-1","refId":1,"kind":"greet","at":1,"updatedAt":2,"whoId":2,"whoName":"妈妈","isSelf":false,"text":"收到妈妈的问候：记得吃药","state":"待你回复","messageId":1,"body":"记得吃药","replied":false,"templateId":"G03","canReply":true,"whoAvatarId":"family_mother_01","whoPlaceholderSlot":0}"#)
        XCTAssertEqual(f.templateId, "G03")
        XCTAssertEqual(f.whoAvatarId, "family_mother_01")
        XCTAssertEqual(f.canReply, true)
        let care = try decode(FeedItem.self, #"{"id":"evt-9","refId":9,"kind":"inactivity","at":1,"updatedAt":2,"whoId":2,"whoName":"妈妈","isSelf":false,"text":"妈妈近 12 小时未记录到外出","state":"家庭关怀已自动发送 · 等待回复","hours":12,"careMessageId":5,"careBody":"下楼散散步吧","careReplied":false,"canReplyCare":true}"#)
        XCTAssertEqual(care.careReplied, false)
        XCTAssertEqual(care.canReplyCare, true)
    }

    func testMessageDecodesTemplateSnapshot() throws {
        let m = try decode(Message.self, #"{"id":1,"kind":"greet","senderId":1,"recipientId":2,"body":"记得吃药","origin":"manual","templateId":"G03","templateVersion":1,"reply":"","replyOptionId":"","repliedAt":0,"createdAt":1,"canReply":false}"#)
        XCTAssertEqual(m.templateId, "G03")
        XCTAssertEqual(m.templateVersion, 1)
    }
}

// MARK: - V4.12.6 今日行程 · 地点汇总（visits / itineraryEdges）

final class TrackResultV4126DecodingTests: XCTestCase {
    private func decode(_ json: String) throws -> TrackResult {
        try JSONDecoder().decode(TrackResult.self, from: Data(json.utf8))
    }

    func testDecodesVisitsAndEdges() throws {
        let result = try decode("""
        {"latest":{"lat":31.23,"lng":121.47,"acc":8,"ts":1700000000000,"placeName":"家"},
         "points":[],"segments":[],"serverTime":1700000100000,
         "itineraryStatus":"ok",
         "visits":[
           {"id":"stay/1700000000000","kind":"stay","name":"家","start":1700000000000,"end":1700000600000,
            "durationMs":600000,"firstId":"1700000000000","lastId":"1700000600000","lat":31.23,"lng":121.47},
           {"id":"activity/1700001000000","kind":"activity","name":"阳光花园小区","start":1700001000000,
            "end":1700001600000,"durationMs":600000,"firstId":"1700001000000","lastId":"1700001600000",
            "lat":31.2301,"lng":121.4701}],
         "itineraryEdges":[
           {"from":"a","to":"b","level":1,"fromTs":1700001000000,"toTs":1700001100000,
            "fromLat":31.2301,"fromLng":121.4701,"toLat":31.2302,"toLng":121.4702},
           {"from":"b","to":"a","level":2,"fromTs":1700001200000,"toTs":1700001300000,
            "fromLat":31.2302,"fromLng":121.4702,"toLat":31.2301,"toLng":121.4701}]}
        """)
        XCTAssertEqual(result.itineraryStatus, "ok")
        XCTAssertEqual(result.visits.map(\.kind), [.stay, .activity])
        XCTAssertEqual(result.visits.map(\.name), ["家", "阳光花园小区"])
        XCTAssertEqual(result.visits[0].durationMs, 600_000)
        XCTAssertEqual(result.itineraryEdges.map(\.level), [.first, .second])
        XCTAssertEqual(result.itineraryEdges[1].fromTs, 1_700_001_200_000)
    }

    func testLegacyServerWithoutV4126FieldsFallsBack() throws {
        // ≤ V4.12.5 服务端：无 visits / itineraryStatus / itineraryEdges → 空且 nil，页面退回 sections
        let result = try decode(#"{"latest":null,"points":[],"segments":[],"serverTime":1700000000000,"sections":[],"strokes":[],"breaks":[]}"#)
        XCTAssertNil(result.itineraryStatus)
        XCTAssertTrue(result.visits.isEmpty)
        XCTAssertTrue(result.itineraryEdges.isEmpty)
    }
}
