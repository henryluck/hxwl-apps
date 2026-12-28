# App Backend API Server

客户端请求代理服务：解密客户端 AES-128-CBC 密文请求，重构为上游明文请求并转发，再把上游响应统一重映射为本服务包络返回。

**一台 server 服务 3 个产品线**（prdId 由客户端 adhead 透传，服务端按它分流）：

| prdId | 产品 | 响应格式 | 业务 |
|---|---|---|---|
| 4115205 | 产品线 A | 明文包络 | 天枢代理 + 天气/高程/AI 对话/订阅策略 |
| 4115206 | 智能卫星导航 com.hxwl.wxdh | 明文包络 | 同上 |
| 4115211 | 「在这儿吗」zaizhe-app | `{"enc": base64(AES(JSON))}` | 天枢代理（同上）+ 家庭业务（`FAMILY_ENABLED` 开关） |

> ⚠️ 「在这儿吗」客户端要求**响应也加密**（其他两个产品线是明文）。服务端按 adhead 的 `prdId` 判断：只有 `ZAIZHE_PRD_IDS`（默认 `4115211`）内的请求才把响应包成 `{"enc": ...}`，另外两个产品线零变化。
> ⚠️ 三条产品线**共用同一份 `AES_KEY`/`AES_IV`**（请求解密用），在这儿吗客户端 `spec.json` 须与本 server `.env` 一致。

## 响应包络

所有 JSON 接口（除 SSE 流）统一返回：

```json
{"ok": true,  "code": 0,    "message": "",       "result": { ...业务数据... }}
{"ok": false, "code": 9001, "message": "请求解密失败"}
```

「在这儿吗」（prdId ∈ ZAIZHE_PRD_IDS 且 ENCRYPT_RESPONSES=true）的响应整体再加密一层：`{"enc": "<base64 AES-128-CBC(上述包络)>"}`，客户端用同一密钥解密。

- 成功：`ok=true`、`code=0`、`result` 为业务数据
- 失败：`ok=false`、`code` 为错误码、无 `result`
- 上游的 `{success, code, msg, data}` 由 `remap_upstream` 转为上述形状后返回，客户端只见到一种包络
- 上游业务错误码（如 `310002`、`310003`）原样透传在 `code` 字段

## 配置

1. `cp .env.example .env`
2. 在 `.env` 填入 `TIANXU_APP_KEY` / `TIANXU_APP_SECRET`（上游开发者后台获取）。
3. `TIANXU_ENV`：`test`（open-test）/ `prod`（open-api）；天枢基础地址可用 `TIANXU_BASE_URL_TEST` / `TIANXU_BASE_URL_PROD` 覆盖。
4. **prdId 由客户端透传**（App 的 `spec.json → integrations.edge.prdId` 为唯一权威来源，服务端不覆盖、也不做产品白名单），一台 server 零配置可同时服务多个 App；客户端未带 prdId 时服务端本地拦截为 `9004`。
   当前接入的产品线（2026-10-27 确认）：`4115206`（智能卫星导航 com.hxwl.wxdh）/ `4115205`（另一产品线）——**共用本 server 与同一份 AES 密钥**。
5. `AES_KEY` / `AES_IV`：客户端信封的 AES-128 密钥/偏移（16 字节 ASCII），须与客户端 `spec.json` 一致。**勿复用任何旧工程密钥，务必重新生成。** 换密钥时所有共用此 server 的 App 必须同步更新 spec.json 后一起发版。
6. 天气：`QWEATHER_KID` / `QWEATHER_PROJECT_ID` / `QWEATHER_API_HOST` / `QWEATHER_PRIVATE_KEY_PATH`（Ed25519 私钥仅在服务端）。
7. 对话：`SILICONFLOW_API_KEY`（仅服务端持有，绝不下发客户端）。

## 启动

```bash
pip install -r requirements.txt
uvicorn app.main:app --host 0.0.0.0 --port 8000 --reload
```

启动后访问 `http://127.0.0.1:8000/docs` 查看全部接口（需 `.env` 设 `DOCS_ENABLED=true`；默认屏蔽，生产等非本地环境务必保持关闭）。

## 接口（19 个，客户端把占位符替换为对应真实地址）

| 客户端占位符 | 真实路径 |
|---|---|
| 登录-URL | `POST /api/v1/session/start` |
| 归因-URL | `POST /api/v1/install/attribute` |
| 上报数盟id-URL | `POST /api/v1/device/union` |
| 查询商品列表-URL | `POST /api/v1/store/catalog` |
| 商品下单-URL | `POST /api/v1/store/order` |
| 恢复购买-URL | `POST /api/v1/store/restore` |
| 验单-URL | `POST /api/v1/store/verify` |
| 上报支付状态-URL | `POST /api/v1/store/state` |
| 关键行为回传-URL | `POST /api/v1/action/report` |
| 上报埋点数据-URL | `POST /api/v1/telemetry/event` |
| 上报用户属性-URL | `POST /api/v1/telemetry/profile` |
| 埋点批量事件-URL | `POST /api/v1/telemetry/event/batch` |
| 订阅策略-URL | `POST /api/v1/paywall/strategy` |
| 兜底套餐-URL | `POST /api/v1/paywall/fallback`（后台配置的兜底套餐，独立接口） |
| 意见反馈-URL | `POST /api/v1/support/feedback`（本地 SQLite 持久化） |
| AI对话-URL | `POST /api/v1/assistant/chat`（LLM 流式转发） |
| 天气-URL | `POST /api/v1/forecast/now`、`/24h`、`/7d`（天气上游代理） |
| 高程-URL | `POST /api/v1/terrain/height`（高程服务代理） |

### AI 对话接口（流式）

- 请求：与其他接口一致的 AES 加密信封，`data` 内为 `{"messages": [{"role": "system|user|assistant", "content": "..."}], "model": "可选，须在白名单内"}`
- 响应：`text/event-stream`（SSE），原样透传上游 OpenAI 兼容事件（`data: {...}` … `data: [DONE]`）
- 流开始前失败：HTTP 200 + 标准错误信封；流中途失败：流内追加 `data: {"error":{...}}` 后以 `data: [DONE]` 收尾
- 上游模型/Key/白名单/超时由服务端 `.env` 配置（`SILICONFLOW_*`、`LLM_TIMEOUT_SEC`），Key 绝不下发给客户端
- 历史模式（`CHAT_HISTORY_MODE`）：`full`=全量历史发上游（默认）/ `current_only`=只发当前问题
- 限流：每设备默认 10 次/分钟 + 200 次/天（`RATE_LIMIT_PER_MIN/DAY`），超限返回 9007

### 运营配置页（paywall 策略映射表）

- 页面：`https://<域名>/admin.html`（静态页，无数据；数据经 API + 令牌访问）
- API：`GET/PUT /api/v1/admin/paywall/map`，请求头 `X-Admin-Token: <ADMIN_TOKEN>`
- 鉴权：`.env` 的 `ADMIN_TOKEN`（生成：`python3 -c "import secrets; print(secrets.token_hex(24))"`）。
  **空/不配置 = 管理接口全部 404（功能关闭）**，令牌错误同样 404（不暴露功能存在信号）。
- 编辑对象：`data/paywall_strategy_map.json`（订阅页 A/B/C/D 策略分流映射）。
  整单校验（非法整单拒绝、绝不半写）：顶层只允许 `_comment/default_plan/plans/strategy_map`；
  plans 代号仅 A/B/C/D 且 product_id 非空；strategy_map 每行「策略ID=套餐」且套餐须在 plans 中已定义。
- 保存即生效：原子写（tmp+replace）+ 强制 mtime 热重载，无需重启、无需 SSH。
- **`default_plan` = 兜底套餐（后台说了算）**：独立接口 `POST /api/v1/paywall/fallback`
  只读 `default_plan` 指向的套餐，下发 `{plan, productId, copy}`；客户端启动拉取并缓存，
  策略接口失败/查不到决策时按该兜底套餐显示价格。管理页改 `default_plan` 保存即全量生效
  （老用户下次成功拉取后跟随），无需发版。未配/配错时接口返回 `result: null`（客户端维持本地兜底）。

## 错误码

| code | 含义 |
|---|---|
| 0 | 成功 |
| 9000 | 本 server 内部错误 |
| 9001 | 请求解密失败 |
| 9002 | 上游凭证未配置 |
| 9003 | 上游不可达（网络失败或响应非 JSON） |
| 9004 | 请求业务参数缺失或类型错误 |
| 9005 | 对话上游 Key 未配置 |
| 9006 | 对话上游不可达 |
| 9007 | 对话请求超过限流阈值 |
| 9010 | 领域上游接口失败（天气/高程） |
| 9011 | 天气上游凭证未配置 |
| 9020 | 需要有效订阅（在这儿吗家庭业务） |
| 9021 | 未登录或会话失效（在这儿吗） |
| 9023 | 邀请码无效（在这儿吗） |
| 9024 | 已在家庭中（在这儿吗） |
| 9025 | 无权限，仅家庭创建者可操作（在这儿吗） |
| 9026 | 家庭已满（在这儿吗） |
| 9027 | SOS 已不是待响应状态（在这儿吗） |
| 9028 | 参数业务校验失败（在这儿吗） |
| 31xxxx | 上游业务错误码（原样透传） |

## 「在这儿吗」家庭业务（FAMILY_ENABLED）

`FAMILY_ENABLED=false`（默认）时整块业务关闭：不挂路由、不建库、不跑定时任务、不做 family 专属启动校验——对另外两个产品线零变化。开启后额外提供 30 个接口（Apple 登录、家庭与成员、订阅权益、常用地点、位置与围栏、动态、问候、SOS、APNs 推送、设备登记），数据存本地 SQLite，完整接口表与客户端对接注意见老仓库 README 或 `app/family/routers_*.py` 各路由 docstring。

**天枢代理类接口（登录/商品/验单/埋点等）三条产品线共用同一份实现**，在这儿吗额外做两件事：

- `/api/v1/store/verify`、`/restore`：请求里 `expiresAtMs`/`productId`/`originalTransactionId`/`environment` 四个字段摘出来记入服务端权益表（家庭业务据此做订阅门控），**不转发天枢**；不带这些字段的请求（其他产品线）原样转发、行为不变。
- 权益写入失败只记日志、不影响验单/恢复结果。

开启步骤：

```bash
# 1. 生成会话密钥（prod 必填；多 worker 必须同一把）
python3 -c "import secrets; print(secrets.token_hex(32))"
# 2. .env 里设 FAMILY_ENABLED=true、SESSION_SECRET=<上一步>、APPLE_BUNDLE_ID=<Bundle ID>，
#    需要推送再配 APNS_KEY_ID / APNS_TEAM_ID / APNS_PRIVATE_KEY_PATH / APNS_TOPIC 四项
# 3. 重启服务（启动时自动建表/迁移 data/zaizhe.db）
```

模拟器联调登录（开发旁路，仅非 prod）：

```bash
.venv/bin/python scripts/dev_apple_auth.py serve --port 8099   # 本地假 Apple 签发方
# .env 设 APPLE_JWKS_URL=http://127.0.0.1:8099/.well-known/jwks.json 后重启服务端
.venv/bin/python scripts/dev_apple_auth.py mint sim-parent       # 签一个 identityToken 给 App 联调
```

## 联调

```bash
# 4115205 / 4115206（默认 4115205；PRD_ID 环境变量切换）
python scripts/make_request.py --url http://127.0.0.1:8000/api/v1/session/start --data '{}'
# 在这儿吗（4115211）：响应 {"enc":...} 会自动解密打印
PRD_ID=4115211 python scripts/make_request.py --url http://127.0.0.1:8000/api/v1/family/lookup --data '{"code":"000000"}'
PRD_ID=4115211 python scripts/make_request.py --url http://127.0.0.1:8000/api/v1/family/bootstrap --token <token>
```

## 测试

```bash
pytest -q
```

## 部署

```bash
./scripts/deploy_prod.sh   # 默认部署到 znwxdh.gzhuanxiwl.com（→ 123.57.186.174）
# 也可显式覆盖：
DEPLOY_HOST=<服务器公网IP> DEPLOY_DOMAIN=<生产域名> ./scripts/deploy_prod.sh
```

## 备份

生产机由 systemd timer `edge-api-backup.timer` 每天 **02:00**（Asia/Shanghai）触发 `scripts/backup_data.sh`，备份落在 `/opt/edge-api-backups/<YYYYMMDD-HHMM>/`，**滚动保留最近 3 天**。部署脚本会自动安装/刷新该 timer。

| 内容 | 方式 |
|---|---|
| `data/*.db`（zaizhe.db / feedback.db） | `sqlite3.Connection.backup()` 一致性快照 + `integrity_check`（库是 WAL 模式，**不能直接 cp**） |
| `data/avatars/`、`.env`、`keys/`、`data/paywall_strategy_map.json` | `files.tar.gz` |
| 校验 | `SHA256SUMS`（`sha256sum -c SHA256SUMS`） |

```bash
# 服务器上
systemctl list-timers edge-api-backup.timer              # 下次触发时间
journalctl -u edge-api-backup.service --since today      # 运行日志
sudo -u edgeapp /opt/edge-api/scripts/backup_data.sh     # 手动备份
DRY_RUN=1 sudo -u edgeapp -E /opt/edge-api/scripts/backup_data.sh   # 只看将删哪些
KEEP_DAYS=7 sudo -u edgeapp -E /opt/edge-api/scripts/backup_data.sh # 临时保留 7 天
```

**恢复**：`systemctl stop edge-api` → `cp <backup>/zaizhe.db /opt/edge-api/data/` → 删掉 `zaizhe.db-wal`/`-shm` → `tar xzf files.tar.gz -C /opt/edge-api` → `chown -R edgeapp:edgeapp /opt/edge-api/data` → `systemctl start edge-api`。

> 备份目前只存本机，**磁盘挂了就一起没**。异地容灾（rsync 到 OSS / 另一台机）待接入。

## 客户端替换清单

新 App 客户端内各 `@"xxx-URL"` 占位符替换为上表真实地址（前缀 `https://<你的域名>`）。
