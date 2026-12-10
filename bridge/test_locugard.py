import asyncio
import tempfile
import unittest
from unittest.mock import AsyncMock

from aiohttp import WSMsgType
from aiohttp.test_utils import TestClient, TestServer

from .core import ChannelApp
from .server import application
from .store import Fault


class SessionTest(unittest.IsolatedAsyncioTestCase):
    async def test_identity_and_socket_revocation(self):
        identity = AsyncMock()
        identity.verify.return_value = dict(account_id="acc_1", device_id="dev_2", session_id="s_3")
        with tempfile.TemporaryDirectory() as home:
            app = application(ChannelApp(home, provider_kind="echo"), locugard=identity)
            async with TestClient(TestServer(app)) as client:
                response = await client.get("/api/v1/session")
                self.assertEqual(response.status, 200)
                session = await response.json()
                self.assertEqual((session["account_id"], session["device_id"]), ("acc_1", "dev_2"))
                ws = await client.ws_connect("/api/v1/events?after=0")
                identity.verify.side_effect = Fault(401, "unauthorized")
                async with asyncio.timeout(6):
                    while (await ws.receive()).type != WSMsgType.CLOSE:
                        self.assertFalse(ws.closed)
                self.assertEqual(ws.close_code, 1008)
