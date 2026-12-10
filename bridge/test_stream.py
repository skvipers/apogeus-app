import asyncio
import tempfile
import threading
import unittest
from pathlib import Path

from aiohttp.test_utils import TestClient, TestServer
from apogeus.providers import Completion, ProviderError

from .core import ChannelApp
from .server import application


class WaitingProvider:
    name = "test-stream"

    def __init__(self, fail):
        self.finish = threading.Event()
        self.fail = fail

    def complete_stream(self, system, prompt, *, on_delta, images=None):
        on_delta("Hello")
        if not self.finish.wait(8):
            raise RuntimeError("test timed out")
        on_delta("@thought private")
        if self.fail:
            raise ProviderError("interrupted")
        return Completion("Final answer", self.name)


class StreamingTest(unittest.IsolatedAsyncioTestCase):
    async def exchange(self, home, provider):
        app = ChannelApp(home, provider=provider)
        (Path(home) / "data/modules/projects/config.json").write_text('{"roots":[]}')
        token = "t" * 32
        async with TestClient(
            TestServer(application(app, token)),
            headers={"Authorization": "Bearer " + token},
        ) as http:
            base = "/api/v1/"

            async def snapshot():
                return await (await http.get(base + "snapshot")).json()

            cursor = (await snapshot())["cursor"]
            response = await http.post(
                base + "messages",
                json={"text": "test"},
                headers={"Idempotency-Key": "q"},
            )
            owner = await response.json()
            job = asyncio.create_task(asyncio.to_thread(app.process_one))
            try:
                async with http.ws_connect(base + "events?after=" + cursor) as ws:
                    events = [await ws.receive_json(timeout=4) for _ in range(3)]
                    self.assertEqual(
                        [e["type"] for e in events],
                        ["message.created", "message.created", "message.delta"],
                    )
                    mid = events[1]["data"]["id"]
                    self.assertEqual(events[2]["data"], {"id": mid, "delta": "Hello"})
                partial = await snapshot()
                self.assertEqual(partial["messages"][-1]["status"], "streaming")
                self.assertEqual(partial["messages"][-1]["text"], "Hello")
                async with http.ws_connect(
                    base + "events?after=" + partial["cursor"]
                ) as ws:
                    provider.finish.set()
                    event = await ws.receive_json(timeout=4)
                    self.assertEqual(event["type"], "message.updated")
                    result = event["data"]
                    self.assertEqual(
                        (result["id"], result["reply_to"]), (mid, owner["id"])
                    )
                    self.assertEqual(
                        result["status"], "failed" if provider.fail else "complete"
                    )
                    self.assertNotIn("private", result["text"])
                    if not provider.fail:
                        self.assertEqual(result["text"], "Final answer")
                self.assertEqual(len((await snapshot())["messages"]), 2)
            finally:
                provider.finish.set()
                await job
                if app.memory._db:
                    app.memory._db.close()

    async def test_resume_and_final(self):
        with tempfile.TemporaryDirectory() as home:
            await self.exchange(home, WaitingProvider(False))

    async def test_error_after_delta(self):
        with tempfile.TemporaryDirectory() as home:
            await self.exchange(home, WaitingProvider(True))
