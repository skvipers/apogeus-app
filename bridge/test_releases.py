"""Tests for /releases/ static distribution and dynamic AppInstaller generation."""
import json
import tempfile
import unittest
from pathlib import Path

from aiohttp.test_utils import AioHTTPTestCase

from .server import application
from .store import Store


class _DummyCore:
    def __init__(self, tmp: Path):
        self.store = Store(tmp / "owner_api.sqlite3")
        self.releases = tmp / "releases"
        self.releases.mkdir(parents=True, exist_ok=True)


class ReleasesTest(AioHTTPTestCase):
    async def get_application(self):
        self._tmp = tempfile.TemporaryDirectory()
        root = Path(self._tmp.name)
        self.core = _DummyCore(root)
        self.releases = self.core.releases
        (self.releases / "Apogeus-0.1.0.8-x64.msix").write_bytes(b"MSIX-DATA")
        (self.releases / "Apogeus-0.1.0+8.apk").write_bytes(b"APK-DATA")
        (self.releases / "Apogeus-publisher.cer").write_bytes(b"CER-DATA")
        (self.releases / "secret.key").write_bytes(b"SECRET")
        (self.releases / "latest.json").write_text(
            json.dumps(
                {
                    "version": "0.1.0",
                    "build": 8,
                    "api_version": 1,
                    "notes": "Auto-update test",
                    "publisher": "CN=Apogeus Local Publisher",
                    "artifacts": {
                        "windows": {
                            "filename": "Apogeus-0.1.0.8-x64.msix",
                            "msix_version": "0.1.0.8",
                            "size": 9,
                            "sha256": "abc",
                        },
                        "android": {
                            "filename": "Apogeus-0.1.0+8.apk",
                            "size": 8,
                            "sha256": "def",
                        },
                    },
                }
            ),
            encoding="utf-8",
        )
        return application(
            self.core,
            token="t" * 32,
            releases_dir=self.releases,
        )

    async def tearDownAsync(self):
        await super().tearDownAsync()
        self._tmp.cleanup()

    async def test_public_release_endpoints_and_security(self):
        r = await self.client.get("/releases/latest.json")
        self.assertEqual(r.status, 200)
        data = await r.json()
        self.assertEqual(data["build"], 8)
        self.assertTrue(data["artifacts"]["windows"]["url"].endswith("/releases/Apogeus-0.1.0.8-x64.msix"))
        self.assertTrue(data["artifacts"]["windows"]["appinstaller_url"].endswith("/releases/Apogeus.appinstaller"))

        r = await self.client.get("/releases/Apogeus.appinstaller")
        self.assertEqual(r.status, 200)
        xml = await r.text()
        self.assertIn('Version="0.1.0.8"', xml)
        self.assertIn("/releases/Apogeus-0.1.0.8-x64.msix", xml)

        r = await self.client.get("/releases/")
        self.assertEqual(r.status, 200)
        html_body = await r.text()
        self.assertIn("0.1.0+8", html_body)
        self.assertIn("Apogeus.appinstaller", html_body)
        self.assertIn("Apogeus-publisher.cer", html_body)

        r = await self.client.get("/releases/Apogeus-0.1.0.8-x64.msix")
        self.assertEqual(r.status, 200)
        self.assertEqual(await r.read(), b"MSIX-DATA")

        # Disallowed extension and traversal must be rejected
        self.assertEqual((await self.client.get("/releases/secret.key")).status, 404)
        self.assertEqual((await self.client.get("/releases/..%2Fowner_api.sqlite3")).status, 404)

        # API routes still require authentication
        self.assertEqual((await self.client.get("/api/v1/session")).status, 401)
