import unittest

from aiohttp import FormData
from aiohttp.test_utils import TestClient, TestServer

from mock.server import app


class ContractTest(unittest.IsolatedAsyncioTestCase):
    async def test_replay_retry_and_decision(self):
        async with TestClient(TestServer(app(0))) as client:
            base = "/api/v1/"
            async def write(path, key, data, **headers):
                return await client.post(base+path,json=data,headers={"Idempotency-Key":key,**headers})
            initial = await (await client.get(base+"snapshot")).json()
            request = {"text":"/approve"}
            lost = await write("messages","m",request,**{"X-Mock-Failure":"after"})
            self.assertEqual(lost.status,503)
            retry = await write("messages","m",request)
            self.assertEqual(retry.status,201)
            async with client.ws_connect(base+"events?after="+initial["cursor"]) as ws:
                events = [await ws.receive_json(timeout=2) for _ in range(3)]
            self.assertEqual([e["type"] for e in events],["message.created","message.created","action.updated"])
            action = events[-1]["data"]
            path = "actions/"+action["id"]+"/decision"
            async with client.ws_connect(base+"events?after="+events[-1]["cursor"]) as ws:
                self.assertEqual((await write(path,"d",{"choice":"once"})).status,200)
                self.assertEqual((await ws.receive_json(timeout=2))["data"]["state"],"approved")
            self.assertEqual((await write(path,"other",{"choice":"cancel"})).status,409)
            snapshot = await (await client.get(base+"snapshot")).json()
            self.assertEqual(len(snapshot["messages"]),3)
            self.assertEqual(snapshot["actions"],[])
            form = FormData()
            form.add_field("file",b"hello",filename="note.txt",content_type="text/plain")
            upload = await client.post(base+"attachments",data=form,headers={"Idempotency-Key":"f"})
            self.assertEqual(upload.status,201)
            attachment = await upload.json()
            content = await client.get(base+"attachments/"+attachment["id"]+"/content")
            self.assertEqual(await content.read(),b"hello")

    async def test_streamed_reply_replays_with_same_id(self):
        async with TestClient(TestServer(app(.02))) as client:
            base = "/api/v1/"
            initial = await (await client.get(base+"snapshot")).json()
            response = await client.post(base+"messages", json={"text":"hello"},
                                         headers={"Idempotency-Key":"stream"})
            owner = await response.json()
            async with client.ws_connect(base+"events?after="+initial["cursor"]) as ws:
                events = [await ws.receive_json(timeout=2) for _ in range(3)]
                draft, first = events[1:]
                self.assertEqual(draft["data"]["reply_to"],owner["id"])
                self.assertEqual(first["type"],"message.delta")
            async with client.ws_connect(base+"events?after="+first["cursor"]) as ws:
                second = await ws.receive_json(timeout=2)
                final = await ws.receive_json(timeout=2)
                self.assertEqual(second["type"],"message.delta")
                self.assertEqual(final["type"],"message.updated")
                self.assertEqual(final["data"]["id"],draft["data"]["id"])
                self.assertEqual(final["data"]["text"],first["data"]["delta"]+second["data"]["delta"])
                self.assertEqual(final["data"]["status"],"complete")
