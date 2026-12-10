import asyncio
import tempfile
import unittest
from pathlib import Path
from unittest.mock import Mock

from aiohttp import FormData
from aiohttp.test_utils import TestClient, TestServer
from apogeus.assistant import Reply
from apogeus.permissions import Action, Level, Risk

from .core import ChannelApp
from .server import application


class ChannelTest(unittest.IsolatedAsyncioTestCase):
    async def test_owner_channel(self):
        with tempfile.TemporaryDirectory() as home:
            token = "test-only" * 5
            core = ChannelApp(home, provider_kind="echo")
            (Path(home) / "data/modules/projects/config.json").write_text(
                '{"roots":[]}', encoding="utf-8"
            )
            headers = {"Authorization": "Bearer " + token}
            async with TestClient(TestServer(application(core, token))) as http:
                base = "/api/v1/"

                async def read(path):
                    response = await http.get(base + path, headers=headers)
                    self.assertEqual(response.status, 200)
                    return await response.json()

                async def write(path, data, key, method="POST", expected=200):
                    task = asyncio.create_task(
                        http.request(
                            method,
                            base + path,
                            json=data,
                            headers={**headers, "Idempotency-Key": key},
                        )
                    )
                    async with asyncio.timeout(4):
                        while not task.done():
                            core.pump()
                            await asyncio.sleep(0.01)
                    response = task.result()
                    self.assertEqual(response.status, expected, await response.text())
                    return await response.json()

                self.assertEqual((await http.get(base + "snapshot")).status, 401)
                session = await read("session")
                snap = await read("snapshot")
                form = FormData()
                form.add_field(
                    "file", b"hello", filename="note.txt", content_type="text/plain"
                )
                upload = await http.post(
                    base + "attachments",
                    data=form,
                    headers={**headers, "Idempotency-Key": "f"},
                )
                f = await upload.json()
                request = {"text": "hello", "attachment_ids": [f["id"]]}
                async with http.ws_connect(
                    base + "events?after=" + snap["cursor"], headers=headers
                ) as ws:
                    first = await write("messages", request, "m", expected=201)
                    core.pump()
                    self.assertEqual(
                        (await ws.receive_json(timeout=2))["data"]["id"], first["id"]
                    )
                    self.assertIn(
                        "echo:", (await ws.receive_json(timeout=2))["data"]["text"]
                    )
                self.assertEqual(
                    await write("messages", request, "m", expected=201), first
                )
                await write("messages", {"text": "different"}, "m", expected=409)
                tg = Mock()
                core.on_owner(tg, "from Telegram")
                self.assertTrue(tg.send.called)
                rows = (await read("snapshot"))["messages"]
                self.assertEqual(
                    [m["origin"] for m in rows], ["app", "app", "telegram", "telegram"]
                )
                self.assertIn("from Telegram", str(core.assistant.history()))
                core.guests.handle = Mock(
                    return_value=Mock(to_guest="private reply", to_owner=None)
                )
                core.on_guest(tg, {"chat_id": 27, "text": "private question"})
                tg.send_to.assert_called_with(27, "private reply")
                self.assertEqual((await read("snapshot"))["messages"], rows)
                core._deliver_report(None, Reply("initiative"))
                self.assertEqual(
                    (await read("snapshot"))["messages"][-1]["origin"], "core"
                )
                seen = []
                outcome = core.permissions.submit(
                    Action(
                        "integration.test",
                        Level.ASK,
                        "test",
                        lambda: seen.append(True) or "done",
                        risk=Risk.HIGH,
                    )
                )
                aid = str(outcome.pending_id)
                with core.store.tx() as db:
                    core.capture(
                        db,
                        Reply("test", buttons=core.assistant.confirm_buttons(int(aid))),
                        "core",
                    )
                await write(
                    "actions/" + aid + "/decision",
                    {"choice": "always"},
                    "bad",
                    expected=422,
                )
                await write("actions/" + aid + "/decision", {"choice": "once"}, "once")
                await write("actions/" + aid + "/decision", {"choice": "once"}, "once")
                core.on_callback(
                    tg, {"data": "perm:yes:" + aid, "id": "test", "message_id": 1}
                )
                self.assertEqual(seen, [True])
                settings = await read("settings")
                new = await write(
                    "settings",
                    {
                        "revision": settings["revision"],
                        "assistant_name": "Luna",
                        "style": "brief",
                    },
                    "settings",
                    "PATCH",
                )
                self.assertEqual(new["apply_state"], "pending_restart")
                self.assertEqual(core.personality.style()["verbosity"], 0)
                original_count = len((await read("snapshot"))["messages"])
            restored = ChannelApp(home, provider_kind="echo")
            self.assertEqual(restored.store.ids["instance_id"], session["instance_id"])
            with restored.store.tx() as db:
                self.assertEqual(
                    restored.settings(db)["effective_assistant_name"], "Luna"
                )
                self.assertEqual(
                    len(restored.store.page(db, 999)["messages"]), original_count
                )
                self.assertTrue(
                    db.execute("SELECT 1 FROM requests WHERE k='m'").fetchone()
                )
            for app in (restored, core):
                if app.memory._db:
                    app.memory._db.close()
