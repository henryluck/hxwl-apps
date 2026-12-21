"""问候与报平安：按身份定类型、收发双方必须是家庭成员、只有收件人能回复。"""
import pytest

from app.errors import CODE_BUSINESS_INVALID, FamilyError
from app.family import messages
from tests.family_helpers import HOME, call, family_with_parent, grant, sign_in


async def test_send_sets_kind_by_sender_role(db):
    owner, parent, fid = await family_with_parent(db)
    r = await messages.send(db, parent, {"toUserId": owner, "text": " 天凉注意添衣 "}, 10)
    assert r == {"id": 1, "kind": "peace", "senderId": parent, "recipientId": owner,
                 "body": "天凉注意添衣", "origin": "manual", "reply": "", "repliedAt": 0,
                 "createdAt": 10, "canReply": False}
    r = await messages.send(db, owner, {"toUserId": parent, "text": "记得吃药"}, 11)
    assert (r["kind"], r["senderId"], r["recipientId"]) == ("greet", owner, parent)


async def test_send_validates_recipient_and_length(db):
    owner, parent, fid = await family_with_parent(db)
    for payload in ({"toUserId": owner, "text": "x"},            # 不能给自己发
                    {"toUserId": 999, "text": "x"}, {"toUserId": "abc", "text": "x"},
                    {"toUserId": parent, "text": ""}, {"toUserId": parent, "text": "一" * 51}):
        with pytest.raises(FamilyError) as ei:
            await messages.send(db, owner, payload, 10)
        assert ei.value.code == CODE_BUSINESS_INVALID


async def test_reply_only_by_recipient_and_keeps_latest(db):
    owner, parent, fid = await family_with_parent(db)
    msg = await messages.send(db, owner, {"toUserId": parent, "text": "记得吃药"}, 10)
    with pytest.raises(FamilyError) as ei:  # 发送人不能替收件人回复
        await messages.reply(db, owner, {"messageId": msg["id"], "text": "好"}, 11)
    assert ei.value.code == CODE_BUSINESS_INVALID
    r = await messages.reply(db, parent, {"messageId": msg["id"], "text": "吃过啦"}, 12)
    assert (r["reply"], r["repliedAt"], r["canReply"]) == ("吃过啦", 12, True)
    r = await messages.reply(db, parent, {"messageId": msg["id"], "text": "现在方便"}, 13)
    assert (r["reply"], r["repliedAt"]) == ("现在方便", 13)  # 再次回复覆盖
    with pytest.raises(FamilyError):
        await messages.reply(db, parent, {"messageId": 999, "text": "好"}, 14)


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
    assert (r["kind"], r["recipientId"]) == ("greet", parent_id)
    r = call(client, "/api/v1/message/reply", {"messageId": r["id"], "text": "吃过啦"},
             token=parent_token).json()["result"]
    assert r["reply"] == "吃过啦"
    assert call(client, "/api/v1/message/reply", {"messageId": r["id"], "text": "再来"},
                token=owner_token).json()["code"] == 9028
