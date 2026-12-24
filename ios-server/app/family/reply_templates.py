"""问候回复模板与通知文案（V4.12.2 增量；单一来源：01-需求与测试/交互字典.json）。

模板：每组 3 个有序候选，选项 ID = 模板编号 + .1/.2/.3。发送时冻结 templateId 与
templateVersion 到 messages 行；回复只传 optionId，服务端按发送时快照取文案，客户端不得
自行拼接。旧消息（无 templateId）按方向 + 类别 + 完整原文精确匹配，找不到走 U01。

范围（scope）：本次覆盖 = 现有交互可达；仅兼容 = 只服务历史消息；按需扩展 = 不新增入口，
不自动上线（send 拒绝）。

通知：系统通知只用通用文案（不携带昵称、原文、坐标）；站内文案由各调用方按事件拼。
"""
from typing import Optional

TEMPLATE_VERSION = 1

# id → (kind, message, scope, (c1, c2, c3))
_TEMPLATES = {
    "G01": ("greet", "吃饭了吗", "按需扩展", ("吃过啦", "正准备吃", "一会儿吃")),
    "G02": ("greet", "注意保暖", "本次覆盖", ("知道啦", "已经穿暖了", "你也注意保暖")),
    "G03": ("greet", "记得吃药", "本次覆盖", ("已经吃了", "待会儿吃", "知道啦")),
    "G04": ("greet", "记得喝水", "按需扩展", ("喝过啦", "这就喝", "知道啦")),
    "G05": ("greet", "早点休息", "按需扩展", ("好的", "准备休息了", "你也早点休息")),
    "G06": ("greet", "出门注意安全", "按需扩展", ("知道啦", "会注意的", "已经到家了")),
    "G07": ("greet", "今天怎么样", "按需扩展", ("今天挺好的", "在家休息呢", "给我打个电话")),
    "G08": ("greet", "晚上通电话", "按需扩展", ("好呀", "晚点联系", "现在就可以")),
    "G09": ("greet", "记得吃饭", "仅兼容", ("吃过啦", "一会儿吃", "你也记得吃")),
    "G10": ("greet", "吃过啦", "本次覆盖", ("我也吃过了", "我正准备吃", "好好休息")),
    "G11": ("greet", "天气凉添衣", "仅兼容", ("知道啦", "已经穿暖了", "你也注意保暖")),
    "B01": ("greet", "在忙吗", "本次覆盖", ("现在方便", "晚点联系", "晚上通电话")),
    "B02": ("greet", "爸妈今天挺好", "本次覆盖", ("好的", "那就好", "辛苦啦")),
    "B03": ("greet", "晚上通电话", "本次覆盖", ("好呀", "晚点联系", "现在方便")),
    "B04": ("greet", "记得吃饭", "按需扩展", ("吃过啦", "一会儿吃", "你也记得吃")),
    "B05": ("greet", "注意保暖", "按需扩展", ("知道啦", "穿暖了", "你也是")),
    "B06": ("greet", "加班注意安全", "按需扩展", ("知道啦", "快下班了", "已经到家了")),
    "B07": ("greet", "早点休息", "按需扩展", ("好的", "准备休息了", "你也是")),
    "B08": ("greet", "出门注意安全", "仅兼容", ("知道啦", "会注意的", "已经到家了")),
    "B09": ("greet", "记得喝水", "仅兼容", ("喝过啦", "这就喝", "知道啦")),
    "B10": ("greet", "天气凉添衣", "仅兼容", ("知道啦", "穿暖了", "你也是")),
    "P01": ("peace", "今天挺好的", "本次覆盖", ("那就好", "收到啦", "晚上给你打电话")),
    "P02": ("peace", "我已到家", "本次覆盖", ("到家就好", "收到啦", "好好休息")),
    "P03": ("peace", "刚吃过饭啦", "本次覆盖", ("好的", "我也吃过了", "饭后休息会儿")),
    "P04": ("peace", "出门散散步", "本次覆盖", ("注意安全", "慢慢走", "早点回家")),
    "P05": ("peace", "在家休息呢", "按需扩展", ("好好休息", "收到啦", "晚点联系")),
    "P06": ("peace", "准备睡觉了", "按需扩展", ("晚安", "好好休息", "明天聊")),
    "K01": ("greet", "天凉注意添衣", "本次覆盖", ("知道啦", "已经穿暖了", "你也注意保暖")),
    "K02": ("greet", "早点休息", "本次覆盖", ("好的", "准备休息了", "你也早点休息")),
    "K03": ("greet", "记得吃药", "本次覆盖", ("已经吃了", "待会儿吃", "知道啦")),
    "C01": ("inactivity.care", "", "本次覆盖", ("我挺好的", "在家休息呢", "给我打个电话")),
    "U01": ("original", "", "仅兼容", ("收到啦", "谢谢关心", "晚点联系")),
}
FALLBACK_TEMPLATE_ID = "U01"
CARE_TEMPLATE_ID = "C01"


def template_options(template_id: str) -> list:
    """模板的 3 个有序候选 [{optionId, text}]；未知模板返回 []。"""
    t = _TEMPLATES.get(template_id)
    if not t:
        return []
    return [{"optionId": f"{template_id}.{i + 1}", "text": text} for i, text in enumerate(t[3])]


def template_scope(template_id: str) -> str:
    t = _TEMPLATES.get(template_id)
    return t[2] if t else ""


def resolve_for_send(kind: str, sender_role: str, recipient_role: str, body: str) -> Optional[str]:
    """发送时确定模板：按原文在「可发送」模板中精确匹配；无匹配 → None（自由文本，回复走 U01）。

    可发送 = scope 为「本次覆盖」或「按需扩展」的 greet/peace 模板。注意同一原文可能出现在
    多个方向（如「记得吃药」既是 G03 子女→父母、也是 K03 父母→同辈、还是 G11 的旧句），
    按方向前缀筛选：子女→父母 G、子女→子女 B、父母→子女 P（报平安）或 K、父母→父母 K。
    """
    if kind not in ("greet", "peace"):
        return None
    if kind == "peace":
        prefixes = ("P",)
    elif sender_role == "child" and recipient_role == "parent":
        prefixes = ("G",)
    elif sender_role == "child":
        prefixes = ("B",)
    else:
        prefixes = ("K",)
    for tid, (k, msg, scope, _) in _TEMPLATES.items():
        if tid.startswith(prefixes) and k == kind and msg == body and scope != "仅兼容":
            return tid
    return None


def resolve_for_reply(kind: str, body: str, template_id: Optional[str], origin: str = "manual") -> str:
    """回复时确定模板：优先按发送时冻结的 templateId（版本一致）；旧消息按 kind + 完整原文
    精确匹配；都找不到走 U01。自动关怀一律 C01。"""
    if origin == "auto_care" or kind == "inactivity.care":
        return CARE_TEMPLATE_ID
    if template_id and template_id in _TEMPLATES:
        t = _TEMPLATES[template_id]
        if t[0] == kind and (t[1] == body or not t[1]):
            return template_id
    for tid, (k, msg, _, _) in _TEMPLATES.items():
        if k == kind and msg and msg == body:
            return tid
    return FALLBACK_TEMPLATE_ID


# —— 系统通知通用文案（锁屏不泄露内容；key = 交互字典编号） ——
NOTICE_COPY = {
    "M01": ("收到家人的问候", "家人给你发来了一条问候，点此查看并回复。"),
    "M02": ("家人回复了你", "你发送的问候收到了回复。"),
    "M03": ("家人报平安啦", "收到家人的一条报平安消息。"),
    "M04": ("收到家人的回复", "家人回复了你的报平安消息。"),
    "M05": ("收到一份关心", "家人想了解你的近况，方便时回复一下吧。"),
    "M06": ("家人回复了关怀消息", "点击查看家人的回复。"),
    "M07": ("家人希望你联系", "家人希望与你通话，请及时查看。"),
    "L01": ("家人已到家", "收到新的到家提醒。"),
    "L02": ("家人已离家", "收到新的离家提醒。"),
    "L03": ("家人到达常用地点", "点击查看最新地点动态。"),
    "L04": ("家人离开常用地点", "点击查看最新地点动态。"),
    "L05": ("久未出门提醒", "家人较长时间未记录到外出，建议联系了解近况。"),
    "L08": ("位置共享状态变更", "家人已暂停位置共享。"),
    "S04": ("SOS 紧急求助", "家人发起了紧急求助，请立即查看并联系。"),
    "S05": ("SOS 紧急求助", "家人发起了紧急求助，请立即查看并联系。"),
    "S08": ("求助已有人响应", "家人已响应你的求助。"),
    "S09": ("SOS 求助状态更新", "已有其他家人响应此次求助。"),
    "F02": ("新家人加入", "有新成员加入了你创建的家庭。"),
    "F07": ("家庭关系变更", "你已被移出原家庭，点击查看。"),
}


def notice(code: str) -> tuple:
    """系统通知通用文案 (title, body)；未定义编号返回空文案（调用方不应推送）。"""
    return NOTICE_COPY.get(code, ("", ""))
