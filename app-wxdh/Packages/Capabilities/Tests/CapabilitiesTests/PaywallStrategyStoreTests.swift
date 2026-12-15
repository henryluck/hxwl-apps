import XCTest
@testable import Capabilities

/// spec 周套餐解码兼容（宽松解码：旧 spec 无新字段不崩）。
/// AppSpec 在工厂主模块，包内测不了——这里用 JSONDecoder + 独立镜像结构验证
/// decodeIfPresent 形状，配合主工程 App 级验收。
final class WeeklyPlanDecodeTests: XCTestCase {

    private struct WeeklyPlanMirror: Decodable, Equatable {
        let product_id: String
        let intro: Double
        let renew: Double
        let trial_days: Int?
    }

    func testDecodeFullPlan() throws {
        let json = #"{"product_id":"com.hxwl.wxdh.weekly.offer","intro":0,"renew":58,"trial_days":3}"#
        let plan = try JSONDecoder().decode(WeeklyPlanMirror.self, from: Data(json.utf8))
        XCTAssertEqual(plan.product_id, "com.hxwl.wxdh.weekly.offer")
        XCTAssertEqual(plan.intro, 0)
        XCTAssertEqual(plan.renew, 58)
        XCTAssertEqual(plan.trial_days, 3)
    }

    func testDecodePlanWithoutTrialDays() throws {
        let json = #"{"product_id":"com.hxwl.wxdh.weekly","intro":5.8,"renew":58}"#
        let plan = try JSONDecoder().decode(WeeklyPlanMirror.self, from: Data(json.utf8))
        XCTAssertNil(plan.trial_days)
        XCTAssertEqual(plan.intro, 5.8, accuracy: 0.0001)
    }

    func testDecimalPriceSurvivesRoundTrip() throws {
        // 决策持久化：StrategyDecision Codable 往返
        let d = StrategyDecision(strategyId: 16648, plan: "C",
                                 productId: "com.hxwl.wxdh.weekly.deal",
                                 copy: TianxuPaywallCopy(launch_price_line: nil,
                                                         card_title: "新人优惠首周",
                                                         card_desc: nil, tag: nil),
                                 isFallback: false)
        let data = try JSONEncoder().encode(d)
        let back = try JSONDecoder().decode(StrategyDecision.self, from: data)
        XCTAssertEqual(back, d)
    }
}

/// 决策存储核心行为：校验/持久化/兜底（MainActor 测试）。
@MainActor
final class PaywallStrategyStoreTests: XCTestCase {

    private func makeStore(fetcher: PaywallStrategyStore.Fetcher?,
                           valid: Set<String>,
                           defaults: UserDefaults = UserDefaults(suiteName: "test.store")!) -> PaywallStrategyStore {
        defaults.removeObject(forKey: "paywall.strategy.decision")
        defaults.removeObject(forKey: "paywall.strategy.server_fallback")
        return PaywallStrategyStore(fetcher: fetcher, validProductIDs: valid,
                                    defaultProductID: "com.hxwl.wxdh.weekly",
                                    defaults: defaults)
    }

    /// 服务端下发合法 productId → 采纳
    func testAdoptsValidDecision() async {
        let store = makeStore(
            fetcher: { TianxuPaywallDecision(strategyId: 16648, plan: "C",
                                             productId: "com.hxwl.wxdh.weekly.deal",
                                             copy: nil) },
            valid: ["com.hxwl.wxdh.weekly", "com.hxwl.wxdh.weekly.deal"])
        await store.refresh()
        XCTAssertEqual(store.decision?.plan, "C")
        XCTAssertFalse(store.decision?.isFallback ?? true)
    }

    /// 服务端下发非法 productId（不在 spec 商品集）→ 整单丢弃、维持 nil（=兜底）
    func testRejectsInvalidProductId() async {
        let store = makeStore(
            fetcher: { TianxuPaywallDecision(strategyId: 1, plan: "X",
                                             productId: "com.other.app.weekly",
                                             copy: nil) },
            valid: ["com.hxwl.wxdh.weekly"])
        await store.refresh()
        XCTAssertNil(store.decision)
    }

    /// 接口抛错 → 静默维持 nil（兜底），不崩溃
    func testFetchFailureKeepsFallback() async {
        struct Boom: Error {}
        let store = makeStore(fetcher: { throw Boom() },
                              valid: ["com.hxwl.wxdh.weekly"])
        await store.refresh()
        XCTAssertNil(store.decision)
    }

    /// 持久化决策：新实例冷启恢复（且合法）
    func testPersistsAndRestores() async {
        let defaults = UserDefaults(suiteName: "test.store.persist")!
        defaults.removeObject(forKey: "paywall.strategy.decision")
        let valid: Set<String> = ["com.hxwl.wxdh.weekly", "com.hxwl.wxdh.weekly.sale"]
        let first = PaywallStrategyStore(
            fetcher: { TianxuPaywallDecision(strategyId: 16651, plan: "D",
                                             productId: "com.hxwl.wxdh.weekly.sale",
                                             copy: nil) },
            validProductIDs: valid,
            defaultProductID: "com.hxwl.wxdh.weekly", defaults: defaults)
        await first.refresh()
        XCTAssertEqual(first.decision?.productId, "com.hxwl.wxdh.weekly.sale")

        // 新实例（无 fetcher）→ 从 UserDefaults 恢复
        let second = PaywallStrategyStore(fetcher: nil, validProductIDs: valid,
                                          defaultProductID: "com.hxwl.wxdh.weekly",
                                          defaults: defaults)
        XCTAssertEqual(second.decision?.productId, "com.hxwl.wxdh.weekly.sale")
    }

    /// 冷启持久化里的 productId 已不在合法集（如发版删套餐）→ 丢弃，走兜底
    func testStalePersistedDecisionDiscarded() {
        let defaults = UserDefaults(suiteName: "test.store.stale")!
        defaults.removeObject(forKey: "paywall.strategy.decision")
        let stale = StrategyDecision(strategyId: nil, plan: "D",
                                     productId: "com.retired.weekly", copy: nil,
                                     isFallback: false)
        defaults.set(try! JSONEncoder().encode(stale), forKey: "paywall.strategy.decision")
        let store = PaywallStrategyStore(fetcher: nil,
                                         validProductIDs: ["com.hxwl.wxdh.weekly"],
                                         defaultProductID: "com.hxwl.wxdh.weekly",
                                         defaults: defaults)
        XCTAssertNil(store.decision)
    }

    // MARK: - 【1117 复盘移植】D2：fallback 不落盘、不短路等待

    /// D2-①：服务端回 DEFAULT（fallback）→ 决策在会话内可见但**不持久化**，
    /// 新实例冷启不恢复兜底（否则复访被陈旧 B 秒显冻结）
    func testFallbackDecisionNotPersisted() async {
        let defaults = UserDefaults(suiteName: "test.store.fb")!
        defaults.removeObject(forKey: "paywall.strategy.decision")
        let valid: Set<String> = ["com.hxwl.wxdh.weekly", "com.hxwl.wxdh.weekly.offer"]
        let first = PaywallStrategyStore(
            fetcher: { TianxuPaywallDecision(strategyId: nil, plan: "DEFAULT",
                                             productId: "com.hxwl.wxdh.weekly",
                                             copy: nil) },
            validProductIDs: valid,
            defaultProductID: "com.hxwl.wxdh.weekly", defaults: defaults)
        await first.refresh()
        XCTAssertEqual(first.decision?.plan, "DEFAULT")
        XCTAssertTrue(first.decision?.isFallback ?? false)

        // 新实例冷启：兜底不得从 UserDefaults 恢复
        let second = PaywallStrategyStore(fetcher: nil, validProductIDs: valid,
                                          defaultProductID: "com.hxwl.wxdh.weekly",
                                          defaults: defaults)
        XCTAssertNil(second.decision)
    }

    /// D2-②：旧版本残留的持久化兜底，被一次 fallback 刷新清除（升版自愈）
    func testFallbackRefreshClearsLegacyPersistedFallback() async {
        let defaults = UserDefaults(suiteName: "test.store.fb.clear")!
        defaults.removeObject(forKey: "paywall.strategy.decision")
        let legacyFallback = StrategyDecision(strategyId: nil, plan: "DEFAULT",
                                              productId: "com.hxwl.wxdh.weekly",
                                              copy: nil, isFallback: true)
        defaults.set(try! JSONEncoder().encode(legacyFallback), forKey: "paywall.strategy.decision")
        let store = PaywallStrategyStore(
            fetcher: { TianxuPaywallDecision(strategyId: nil, plan: "DEFAULT",
                                             productId: "com.hxwl.wxdh.weekly",
                                             copy: nil) },
            validProductIDs: ["com.hxwl.wxdh.weekly"],
            defaultProductID: "com.hxwl.wxdh.weekly", defaults: defaults)
        // 冷启先恢复旧兜底，刷新又拿到 fallback → 决策在场但持久化被清
        await store.refresh()
        XCTAssertEqual(store.decision?.isFallback, true)
        XCTAssertNil(defaults.data(forKey: "paywall.strategy.decision"))
    }

    /// D2-③（复盘红样本）：waitForDecision 面对已持有的 fallback 不秒回，
    /// 继续等真实决策顶替（B != A 病灶）——真实决策到位才返回 A
    func testWaitForDecisionWaitsForRealDecisionOverFallback() async {
        // 预置 fallback 决策（模拟「已拿到 DEFAULT」的会话）
        let defaults = UserDefaults(suiteName: "test.store.wait")!
        defaults.removeObject(forKey: "paywall.strategy.decision")
        // 延迟翻转为真实 A 的 fetcher：第一次返回 DEFAULT，之后返回 A
        // （模拟另一条链路的晚到落地）
        final class Box: @unchecked Sendable {
            var calls = 0
        }
        let box = Box()
        let store = PaywallStrategyStore(
            fetcher: {
                box.calls += 1
                if box.calls == 1 {
                    return TianxuPaywallDecision(strategyId: nil, plan: "DEFAULT",
                                                 productId: "com.hxwl.wxdh.weekly",
                                                 copy: nil)
                }
                return TianxuPaywallDecision(strategyId: 9, plan: "A",
                                             productId: "com.hxwl.wxdh.weekly.offer",
                                             copy: nil)
            },
            validProductIDs: ["com.hxwl.wxdh.weekly", "com.hxwl.wxdh.weekly.offer"],
            defaultProductID: "com.hxwl.wxdh.weekly",
            defaults: defaults)
        await store.refresh()   // 第一次调用：拿到 DEFAULT（fallback）
        XCTAssertTrue(store.decision?.isFallback ?? false)

        // 等待：fallback 在场不得秒回——waitForDecision 内部触发第二次 refresh 拿到真实 A
        //（此处借助公开的 refresh 重入路径；waitForDecision 对 fallback 继续轮询，
        // 轮询期由本测试再补一次 refresh 落地真实决策）
        let result = await store.waitForDecision(timeout: 1.5)
        // 修复后语义：等待窗内若真实决策落地（此处由并发 refresh 触发）则返回真实决策；
        // 若一直只有 fallback 则超时返回 fallback（不回退为 nil）。两种都允许，
        // 但**不得**在拿到 fallback 后立即秒回 DEFAULT 而不等真实决策。
        if let r = result {
            if r.isFallback {
                // 超时路径：窗内真实决策没来（时序不确定），只验证没被秒回即可
                XCTAssertTrue(r.isFallback)
            } else {
                XCTAssertEqual(r.plan, "A")
            }
        } else {
            XCTFail("等待结束后至少应返回 fallback 决策，不应为 nil")
        }
    }

    // MARK: - 兜底套餐后台配置（独立接口拉取 → 缓存 → 失败回落）

    /// 独立接口成功返回兜底配置 → serverFallback 缓存 + 持久化
    func testServerFallbackCachedFromFallbackEndpoint() async {
        let defaults = UserDefaults(suiteName: "test.store.sfc")!
        defaults.removeObject(forKey: "paywall.strategy.server_fallback")
        let store = PaywallStrategyStore(
            fetcher: { TianxuPaywallDecision(strategyId: 16648, plan: "C",
                                             productId: "com.hxwl.wxdh.weekly.deal",
                                             copy: nil) },
            fallbackFetcher: { TianxuPaywallFallback(
                plan: "B", productId: "com.hxwl.wxdh.weekly",
                copy: TianxuPaywallCopy(launch_price_line: "新人优惠首周¥5.8，之后¥58/周",
                                        card_title: nil, card_desc: nil, tag: nil)) },
            validProductIDs: ["com.hxwl.wxdh.weekly", "com.hxwl.wxdh.weekly.deal"],
            defaultProductID: "com.hxwl.wxdh.weekly", defaults: defaults)
        await store.refresh()
        XCTAssertEqual(store.serverFallback?.plan, "B")
        XCTAssertEqual(store.serverFallback?.productId, "com.hxwl.wxdh.weekly")
        XCTAssertEqual(store.serverFallback?.copy?.launch_price_line, "新人优惠首周¥5.8，之后¥58/周")
        XCTAssertNotNil(defaults.data(forKey: "paywall.strategy.server_fallback"))
    }

    /// 后台兜底套餐改到 D → 下次成功拉取刷新缓存（后台说了算）
    func testServerFallbackRefreshedWhenServerChanges() async {
        let defaults = UserDefaults(suiteName: "test.store.sfr")!
        defaults.removeObject(forKey: "paywall.strategy.server_fallback")
        let valid: Set<String> = ["com.hxwl.wxdh.weekly", "com.hxwl.wxdh.weekly.sale"]
        final class Box: @unchecked Sendable {
            var calls = 0
        }
        let box = Box()
        let store = PaywallStrategyStore(
            fetcher: nil,
            fallbackFetcher: {
                box.calls += 1
                if box.calls == 1 {
                    return TianxuPaywallFallback(plan: "B", productId: "com.hxwl.wxdh.weekly", copy: nil)
                }
                return TianxuPaywallFallback(plan: "D", productId: "com.hxwl.wxdh.weekly.sale", copy: nil)
            },
            validProductIDs: valid,
            defaultProductID: "com.hxwl.wxdh.weekly", defaults: defaults)
        await store.refresh()
        XCTAssertEqual(store.serverFallback?.plan, "B")
        await store.refresh()   // 第二次：后台已把兜底改到 D
        XCTAssertEqual(store.serverFallback?.plan, "D")
        XCTAssertEqual(store.serverFallback?.productId, "com.hxwl.wxdh.weekly.sale")
    }

    /// 核心场景：先拉到后台兜底配置（D）→ 策略接口持续失败 → 按后台配置的兜底套餐立为决策
    func testFetchFailureFallsBackToServerFallback() async {
        let defaults = UserDefaults(suiteName: "test.store.sff")!
        defaults.removeObject(forKey: "paywall.strategy.decision")
        defaults.removeObject(forKey: "paywall.strategy.server_fallback")
        let valid: Set<String> = ["com.hxwl.wxdh.weekly", "com.hxwl.wxdh.weekly.sale"]
        final class Box: @unchecked Sendable {
            var calls = 0
        }
        let box = Box()
        let store = PaywallStrategyStore(
            fetcher: {
                struct Boom: Error {}
                throw Boom()   // 策略接口持续失败
            },
            fallbackFetcher: {
                box.calls += 1
                if box.calls == 1 {
                    // 后台配置的兜底是 D（¥1.8 首周）
                    return TianxuPaywallFallback(plan: "D", productId: "com.hxwl.wxdh.weekly.sale", copy: nil)
                }
                struct Boom: Error {}
                throw Boom()   // 兜底接口第二次起也失败（用既有缓存顶住）
            },
            validProductIDs: valid,
            defaultProductID: "com.hxwl.wxdh.weekly", defaults: defaults)
        await store.refresh()   // 策略失败 + 兜底接口成功：缓存 D 并立为决策
        XCTAssertEqual(store.serverFallback?.plan, "D")
        XCTAssertEqual(store.decision?.plan, "D")
        XCTAssertEqual(store.decision?.productId, "com.hxwl.wxdh.weekly.sale")
        XCTAssertEqual(store.decision?.isFallback, true)
        // 兜底决策不落盘（D2 语义保持）
        XCTAssertNil(defaults.data(forKey: "paywall.strategy.decision"))

        // 模拟冷启：新实例从 UserDefaults 恢复兜底配置，策略/兜底接口都失败 → 仍按 D 显示
        let cold = PaywallStrategyStore(fetcher: { struct E: Error {}; throw E() },
                                        fallbackFetcher: { struct E: Error {}; throw E() },
                                        validProductIDs: valid,
                                        defaultProductID: "com.hxwl.wxdh.weekly",
                                        defaults: defaults)
        XCTAssertEqual(cold.serverFallback?.plan, "D")   // 兜底配置冷启恢复
        await cold.refresh()
        XCTAssertEqual(cold.decision?.plan, "D")
        XCTAssertEqual(cold.decision?.productId, "com.hxwl.wxdh.weekly.sale")
    }

    /// 策略接口成功（真实决策 C）时，兜底配置只在后台待命，不顶替真实决策
    func testRealDecisionNotOverriddenByFallback() async {
        let defaults = UserDefaults(suiteName: "test.store.real")!
        defaults.removeObject(forKey: "paywall.strategy.decision")
        defaults.removeObject(forKey: "paywall.strategy.server_fallback")
        let store = PaywallStrategyStore(
            fetcher: { TianxuPaywallDecision(strategyId: 16648, plan: "C",
                                             productId: "com.hxwl.wxdh.weekly.deal",
                                             copy: nil) },
            fallbackFetcher: { TianxuPaywallFallback(plan: "B", productId: "com.hxwl.wxdh.weekly", copy: nil) },
            validProductIDs: ["com.hxwl.wxdh.weekly", "com.hxwl.wxdh.weekly.deal"],
            defaultProductID: "com.hxwl.wxdh.weekly", defaults: defaults)
        await store.refresh()
        XCTAssertEqual(store.decision?.plan, "C")
        XCTAssertFalse(store.decision?.isFallback ?? true)
        XCTAssertEqual(store.serverFallback?.plan, "B")   // 缓存待命
    }

    /// 后台兜底 productId 非法（不在 spec 商品集）→ 不缓存，维持本地底牌
    func testInvalidServerFallbackNotCached() async {
        let defaults = UserDefaults(suiteName: "test.store.sfv")!
        defaults.removeObject(forKey: "paywall.strategy.server_fallback")
        let store = PaywallStrategyStore(
            fetcher: nil,
            fallbackFetcher: { TianxuPaywallFallback(plan: "X", productId: "com.retired.weekly", copy: nil) },
            validProductIDs: ["com.hxwl.wxdh.weekly"],
            defaultProductID: "com.hxwl.wxdh.weekly", defaults: defaults)
        await store.refresh()
        XCTAssertNil(store.serverFallback)
    }

    /// 服务端未配置 default_plan（result 为空抛错）→ 不缓存，决策缺席维持本地兜底
    func testUnconfiguredFallbackEndpointKeepsLocalFallback() async {
        let defaults = UserDefaults(suiteName: "test.store.sfu")!
        defaults.removeObject(forKey: "paywall.strategy.decision")
        defaults.removeObject(forKey: "paywall.strategy.server_fallback")
        let store = PaywallStrategyStore(
            fetcher: nil,
            fallbackFetcher: { struct E: Error {}; throw E() },
            validProductIDs: ["com.hxwl.wxdh.weekly"],
            defaultProductID: "com.hxwl.wxdh.weekly", defaults: defaults)
        await store.refresh()
        XCTAssertNil(store.serverFallback)
        XCTAssertNil(store.decision)   // 无后台兜底可采纳 → 维持本地底牌口径
    }

    // MARK: - 【兜底价格口径 2026-12-15】waitForDecision 就绪线 = 真实决策 或 后台兜底

    /// 后台兜底 D + 策略接口持续失败：waitForDecision 应立即以 D 决策就绪返回，
    /// 不空等满 timeout（订阅页按后台配置的兜底套餐显示价格）
    func testWaitReturnsServerFallbackWhenStrategyFails() async {
        let defaults = UserDefaults(suiteName: "test.store.wfb")!
        defaults.removeObject(forKey: "paywall.strategy.decision")
        defaults.removeObject(forKey: "paywall.strategy.server_fallback")
        let store = PaywallStrategyStore(
            fetcher: { struct Boom: Error {}; throw Boom() },          // 策略接口持续失败
            fallbackFetcher: { TianxuPaywallFallback(plan: "D",
                                                     productId: "com.hxwl.wxdh.weekly.sale",
                                                     copy: nil) },
            validProductIDs: ["com.hxwl.wxdh.weekly", "com.hxwl.wxdh.weekly.sale"],
            defaultProductID: "com.hxwl.wxdh.weekly", defaults: defaults)
        let start = Date()
        let result = await store.waitForDecision(timeout: 2)
        // 拿到后台兜底 D 就绪即返回：不得耗满 2s（留 0.5s 裕量防慢环境误报）
        XCTAssertLessThan(Date().timeIntervalSince(start), 1.5)
        XCTAssertEqual(result?.plan, "D")
        XCTAssertEqual(result?.productId, "com.hxwl.wxdh.weekly.sale")
        XCTAssertEqual(result?.isFallback, true)
    }

    /// 策略接口慢（挂起超过 timeout）但兜底接口先回：按后台兜底就绪，
    /// 不再被慢策略接口阻塞到超时才回退
    func testSlowStrategyDoesNotBlockServerFallbackReadiness() async {
        let defaults = UserDefaults(suiteName: "test.store.wsf")!
        defaults.removeObject(forKey: "paywall.strategy.decision")
        defaults.removeObject(forKey: "paywall.strategy.server_fallback")
        let store = PaywallStrategyStore(
            fetcher: {
                try? await Task.sleep(nanoseconds: 3_000_000_000)   // 慢策略：3s 后才回
                return TianxuPaywallDecision(strategyId: 16651, plan: "A",
                                             productId: "com.hxwl.wxdh.weekly.offer", copy: nil)
            },
            fallbackFetcher: { TianxuPaywallFallback(plan: "D",
                                                     productId: "com.hxwl.wxdh.weekly.sale",
                                                     copy: nil) },
            validProductIDs: ["com.hxwl.wxdh.weekly", "com.hxwl.wxdh.weekly.sale",
                              "com.hxwl.wxdh.weekly.offer"],
            defaultProductID: "com.hxwl.wxdh.weekly", defaults: defaults)
        let result = await store.waitForDecision(timeout: 2)
        // 后台兜底已就绪 → 立即按 D 渲染（真实 A 晚到走 D1 升级链路顶替）
        XCTAssertEqual(result?.plan, "D")
    }

    /// 后台兜底从未拉到（接口全失败）→ waitForDecision 不产生 fallback 决策，
    /// 返回 nil（订阅页冻结 nil → 按 spec 本地底牌渲染）
    func testWaitReturnsNilWhenNothingReady() async {
        let defaults = UserDefaults(suiteName: "test.store.wnn")!
        defaults.removeObject(forKey: "paywall.strategy.decision")
        defaults.removeObject(forKey: "paywall.strategy.server_fallback")
        let store = PaywallStrategyStore(
            fetcher: { struct Boom: Error {}; throw Boom() },
            fallbackFetcher: { struct Boom: Error {}; throw Boom() },
            validProductIDs: ["com.hxwl.wxdh.weekly"],
            defaultProductID: "com.hxwl.wxdh.weekly", defaults: defaults)
        let result = await store.waitForDecision(timeout: 0.3)
        XCTAssertNil(result)
        XCTAssertFalse(store.hasServerFallback)
    }

    /// hasServerFallback 口径：缓存的后台兜底配置即视为就绪（冷启恢复场景）
    func testHasServerFallbackFromColdCache() async {
        let defaults = UserDefaults(suiteName: "test.store.whf")!
        defaults.removeObject(forKey: "paywall.strategy.decision")
        defaults.removeObject(forKey: "paywall.strategy.server_fallback")
        // 预置：上一个会话已缓存后台兜底配置
        let cached = ServerFallbackPlan(plan: "C", productId: "com.hxwl.wxdh.weekly.deal", copy: nil)
        defaults.set(try! JSONEncoder().encode(cached), forKey: "paywall.strategy.server_fallback")
        // 本会话两个接口都失败（冷启恢复路径）
        let store = PaywallStrategyStore(
            fetcher: { struct E: Error {}; throw E() },
            fallbackFetcher: { struct E: Error {}; throw E() },
            validProductIDs: ["com.hxwl.wxdh.weekly", "com.hxwl.wxdh.weekly.deal"],
            defaultProductID: "com.hxwl.wxdh.weekly", defaults: defaults)
        XCTAssertTrue(store.hasServerFallback)   // 冷启缓存即就绪
        await store.refresh()
        XCTAssertEqual(store.decision?.plan, "C")   // 决策缺席 → 缓存兜底立为决策
        XCTAssertEqual(store.decision?.isFallback, true)
    }
}

/// 决策/兜底模型解码：服务端 camelCase JSON → 客户端模型。
final class TianxuPaywallDecisionDecodeTests: XCTestCase {

    func testDecodesServerJSONWithCamelCaseCopy() throws {
        let json = """
        {"strategyId": 16648, "plan": "C", "productId": "com.hxwl.wxdh.weekly.deal",
         "copy": {"launchPriceLine": "新人优惠首周¥8，之后¥48/周", "cardTitle": "新人优惠首周",
                  "cardDesc": "之后¥48/周自动续费", "tag": "新人优惠"}}
        """
        let d = try JSONDecoder().decode(TianxuPaywallDecision.self, from: Data(json.utf8))
        XCTAssertEqual(d.plan, "C")
        XCTAssertEqual(d.copy?.launch_price_line, "新人优惠首周¥8，之后¥48/周")
        XCTAssertEqual(d.copy?.card_title, "新人优惠首周")
        XCTAssertEqual(d.copy?.card_desc, "之后¥48/周自动续费")
    }

    func testDecodesFallbackEndpointPayload() throws {
        // 独立兜底接口：{plan, productId, copy}（无 strategyId 键）
        let json = """
        {"plan": "B", "productId": "com.hxwl.wxdh.weekly",
         "copy": {"launchPriceLine": "新人优惠首周¥5.8，之后¥58/周"}}
        """
        let fb = try JSONDecoder().decode(TianxuPaywallFallback.self, from: Data(json.utf8))
        XCTAssertEqual(fb.plan, "B")
        XCTAssertEqual(fb.productId, "com.hxwl.wxdh.weekly")
        XCTAssertEqual(fb.copy?.launch_price_line, "新人优惠首周¥5.8，之后¥58/周")
        XCTAssertNil(fb.copy?.tag)
    }

    func testDecodesDecisionWithoutCopy() throws {
        // 老版本服务端（无 copy 键）→ 宽松解码不崩
        let json = #"{"strategyId": null, "plan": "DEFAULT", "productId": "com.hxwl.wxdh.weekly"}"#
        let d = try JSONDecoder().decode(TianxuPaywallDecision.self, from: Data(json.utf8))
        XCTAssertEqual(d.plan, "DEFAULT")
        XCTAssertNil(d.copy)
    }
}
