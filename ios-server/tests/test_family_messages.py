"""问候与报平安：按身份定类型、收发双方必须是家庭成员、只有收件人能回复（V4.12.2：首回唯一、按模板候选回复）。"""
import pytest

from app.errors import CODE_BUSINESS_INVALID, FamilyError
from app.family import messages
from tests.family_helpers import HOME, call, family_with_parent, grant, sign_in


async def test_send_sets_kind_by_sender_role(db):
    owner, parent, fid = await family_with_parent(db)
    r = await messages.send(db, parent, {"toUserId": owner, "text": " 天凉注意添衣 "}, 10)
    assert r == {"id": 1, "kind": "peace", "senderId": parent, "recipientId": owner,
                 "body": "天凉注意添衣", "origin": "manual", "templateId": "", "templateVersion": 0,
                 "reply": "", "replyOptionId": "", "repliedAt": 0, "createdAt": 10, "canReply": False}
    r = await messages.send(db, owner, {"toUserId": parent, "text": "记得吃药"}, 11)
    assert (r["kind"], r["senderId"], r["recipientId"], r["templateId"]) == ("greet", owner, parent, "G03")
    r = await messages.send(db, parent, {"toUserId": owner, "text": "今天挺好的"}, 12)
    assert (r["kind"], r["templateId"]) == ("peace", "P01")


async def test_send_validates_recipient_and_length(db):
    owner, parent, fid = await family_with_parent(db)
    for payload in ({"toUserId": owner, "text": "x"},            # 不能给自己发
                    {"toUserId": 999, "text": "x"}, {"toUserId": "abc", "text": "x"},
                    {"toUserId": parent, "text": ""}, {"toUserId": parent, "text": "一" * 51}):
        with pytest.raises(FamilyError) as ei:
            await messages.send(db, owner, payload, 10)
        assert ei.value.code == CODE_BUSINESS_INVALID


async def test_reply_only_by_recipient_and_first_reply_wins(db):
    owner, parent, fid = await family_with_parent(db)
    msg = await messages.send(db, owner, {"toUserId": parent, "text": "记得吃药"}, 10)
    with pytest.raises(FamilyError) as ei:  # 发送人不能替收件人回复
        await messages.reply(db, owner, {"messageId": msg["id"], "text": "好"}, 11)
    assert ei.value.code == CODE_BUSINESS_INVALID
    r = await messages.reply(db, parent, {"messageId": msg["id"], "text": "吃过啦"}, 12)
    assert (r["reply"], r["repliedAt"], r["canReply"]) == ("吃过啦", 12, True)
    r = await messages.reply(db, parent, {"messageId": msg["id"], "text": "现在方便"}, 13)  # 已回复：首回唯一
    assert (r["reply"], r["repliedAt"]) == ("吃过啦", 12)
    with pytest.raises(FamilyError):
        await messages.reply(db, parent, {"messageId": 999, "text": "好"}, 14)


async def test_reply_by_option_id_uses_frozen_template(db):
    """回复只传 optionId：按发送时冻结的 templateId 取文案；发送时指定 templateId 与原文不符则拒绝。"""
    owner, parent, fid = await family_with_parent(db)
    msg = await messages.send(db, owner, {"toUserId": parent, "text": "记得吃药"}, 10)
    assert msg["templateId"] == "G03" and msg["templateVersion"] == 1
    opts = await messages.options(db, parent, {"messageId": msg["id"]})
    assert (opts["messageId"], opts["templateId"], opts["templateVersion"], opts["replied"]) == (
        msg["id"], "G03", 1, False)
    assert opts["options"] == [{"optionId": "G03.1", "text": "已经吃了"},
                               {"optionId": "G03.2", "text": "待会儿吃"},
                               {"optionId": "G03.3", "text": "知道啦"}]
    with pytest.raises(FamilyError):  # 发送人不能看候选（不是收件人）
        await messages.options(db, owner, {"messageId": msg["id"]})
    r = await messages.reply(db, parent, {"messageId": msg["id"], "optionId": "G03.2"}, 11)
    assert (r["reply"], r["replyOptionId"], r["repliedAt"]) == ("待会儿吃", "G03.2", 11)
    done = await messages.options(db, parent, {"messageId": msg["id"]})  # 已回复：候选为空、带回读
    assert (done["options"], done["replied"], done["reply"], done["replyOptionId"]) == ([], True, "待会儿吃", "G03.2")
    msg2 = await messages.send(db, owner, {"toUserId": parent, "text": "注意保暖"}, 20)
    with pytest.raises(FamilyError):  # 伪造 optionId 不应静默落回自由文本：用 text 校验兜底
        await messages.reply(db, parent, {"messageId": msg2["id"], "optionId": "G03.1", "text": ""}, 21)
    free = await messages.send(db, owner, {"toUserId": parent, "text": "周末回家吃饭吗"}, 30)
    assert free["templateId"] == "" and free["replyOptionId"] == ""  # 自由文本：无模板
    assert [o["optionId"] for o in (await messages.options(db, parent, {"messageId": free["id"]}))["options"]] == [
        "U01.1", "U01.2", "U01.3"]  # 兜底 U01
    r = await messages.reply(db, parent, {"messageId": free["id"], "text": "回"}, 31)
    assert r["reply"] == "回" and r["replyOptionId"] == ""
    with pytest.raises(FamilyError):  # 发送时可带 templateId，但必须与原文匹配
        await messages.send(db, owner, {"toUserId": parent, "text": "记得吃药", "templateId": "G02"}, 40)
    ok = await messages.send(db, owner, {"toUserId": parent, "text": "记得吃药", "templateId": "G03"}, 41)
    assert ok["templateId"] == "G03"


def test_messages_over_http(family_app):
    client, app = family_app
    owner_token, owner_id = sign_in(client, app, sub="owner", name={"givenName": "小明"})
    code = call(client, "/api/v1/family/create", {"role": "child", "home": HOME},
                token=owner_token).json()["result"]["family"]["inviteCode"]
    parent_token, parent_id = sign_in(client, app, sub="parent", name={"givenName": "妈妈"})
    grant(client, parent_token)
    call(client, "/api/v1/family/join", {"code": code, "role": "parent"}, token=parent_token)
    send = {"toUserId": parent_id, "text": "记得吃药"}
    assert call(client, "/api/v1/message/send", send, token=owner_token).json()["code"] == 9020
    grant(client, owner_token)
    r = call(client, "/api/v1/message/send", send, token=owner_token).json()["result"]
    assert (r["kind"], r["recipientId"], r["templateId"]) == ("greet", parent_id, "G03")
    opts = call(client, "/api/v1/message/options", {"messageId": r["id"]}, token=parent_token).json()["result"]
    assert opts["templateId"] == "G03"
    assert [o["optionId"] for o in opts["options"]] == ["G03.1", "G03.2", "G03.3"]
    assert call(client, "/api/v1/message/options", {"messageId": r["id"]},
                token=owner_token).json()["code"] == 9028  # 只有收件人能取候选
    r = call(client, "/api/v1/message/reply", {"messageId": r["id"], "optionId": "G03.1"},
             token=parent_token).json()["result"]
    assert (r["reply"], r["replyOptionId"]) == ("已经吃了", "G03.1")
    again = call(client, "/api/v1/message/reply", {"messageId": r["id"], "text": "再来"},
                 token=parent_token).json()["result"]  # 首回唯一：第二次不覆盖
    assert again["reply"] == "已经吃了"
    assert call(client, "/api/v1/message/reply", {"messageId": r["id"], "text": "再来"},
                token=owner_token).json()["code"] == 9028
