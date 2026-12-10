"""Serve signed app releases and dynamic Windows AppInstaller manifest."""
from __future__ import annotations

import html
import json
import re
from pathlib import Path
from urllib.parse import quote

from aiohttp import web

ALLOWED_EXTS = {".msix", ".apk", ".cer", ".json"}
SAFE_NAME = re.compile(r"^[A-Za-z0-9._-]{1,128}$")
DEFAULT_PUBLISHER = "CN=Apogeus Local Publisher"


def _origin(req: web.Request) -> str:
    scheme = "https" if req.secure else req.scheme
    return f"{scheme}://{req.host}"


def _read_manifest(releases_dir: Path) -> dict | None:
    path = releases_dir / "latest.json"
    if not path.is_file():
        return None
    try:
        data = json.loads(path.read_text(encoding="utf-8-sig"))
    except (OSError, ValueError):
        return None
    return data if isinstance(data, dict) else None


def render_appinstaller(origin: str, manifest: dict) -> str | None:
    win = (manifest.get("artifacts") or {}).get("windows")
    if not isinstance(win, dict):
        return None
    filename = win.get("filename")
    msix_ver = win.get("msix_version")
    if not filename or not msix_ver or not SAFE_NAME.fullmatch(str(filename)):
        return None
    publisher = str(manifest.get("publisher") or DEFAULT_PUBLISHER)
    package_name = str(win.get("package_name") or "Apogeus.Desktop")
    self_uri = f"{origin}/releases/Apogeus.appinstaller"
    pkg_uri = f"{origin}/releases/{quote(str(filename), safe='')}"
    return (
        '<?xml version="1.0" encoding="utf-8"?>\n'
        '<AppInstaller\n'
        '    xmlns="http://schemas.microsoft.com/appx/appinstaller/2018"\n'
        f'    Version="{html.escape(str(msix_ver), quote=True)}"\n'
        f'    Uri="{html.escape(self_uri, quote=True)}">\n'
        '  <MainPackage\n'
        f'      Name="{html.escape(package_name, quote=True)}"\n'
        f'      Publisher="{html.escape(publisher, quote=True)}"\n'
        f'      Version="{html.escape(str(msix_ver), quote=True)}"\n'
        '      ProcessorArchitecture="x64"\n'
        f'      Uri="{html.escape(pkg_uri, quote=True)}" />\n'
        '  <UpdateSettings>\n'
        '    <OnLaunch HoursBetweenUpdateChecks="0" />\n'
        '  </UpdateSettings>\n'
        '</AppInstaller>\n'
    )


def render_index(origin: str, releases_dir: Path, manifest: dict | None) -> str:
    ver = html.escape(str(manifest.get("version", "—"))) if manifest else "нет релизов"
    build = html.escape(str(manifest.get("build", ""))) if manifest else ""
    notes = html.escape(str(manifest.get("notes", ""))) if manifest else ""
    artifacts = (manifest or {}).get("artifacts") or {}
    win = artifacts.get("windows") if isinstance(artifacts, dict) else None
    and_art = artifacts.get("android") if isinstance(artifacts, dict) else None

    cards = []
    if isinstance(win, dict) and win.get("filename"):
        fn = quote(str(win["filename"]), safe="")
        size_mb = round((win.get("size") or 0) / (1024 * 1024), 1)
        cards.append(
            '<div class="card">'
            '<h2>Windows x64</h2>'
            f'<p><a class="btn primary" href="/releases/Apogeus.appinstaller">Установить / обновить (App Installer)</a></p>'
            f'<p><a href="/releases/{fn}">Скачать MSIX напрямую ({html.escape(str(win["filename"]))}, {size_mb} МБ)</a></p>'
            '</div>'
        )
    if isinstance(and_art, dict) and and_art.get("filename"):
        fn = quote(str(and_art["filename"]), safe="")
        size_mb = round((and_art.get("size") or 0) / (1024 * 1024), 1)
        cards.append(
            '<div class="card">'
            '<h2>Android</h2>'
            f'<p><a class="btn primary" href="/releases/{fn}">Скачать APK ({size_mb} МБ)</a></p>'
            '</div>'
        )

    certs = []
    for cert_name, label in (
        ("Apogeus-publisher.cer", "Сертификат издателя Apogeus (для установки MSIX на Windows)"),
        ("locugard-local-ca.cer", "Корневой CA локальной сети (для доверия HTTPS на Windows и Android)"),
    ):
        if (releases_dir / cert_name).is_file():
            certs.append(f'<li><a href="/releases/{cert_name}">{html.escape(label)}</a></li>')

    certs_html = (
        '<div class="card"><h2>Сертификаты для нового устройства</h2><ul>'
        + "".join(certs)
        + '</ul></div>'
        if certs
        else ""
    )
    notes_html = f'<p class="notes">{notes}</p>' if notes else ""
    title_ver = f"{ver}+{build}" if build else ver
    return f"""<!doctype html>
<html lang="ru">
<head>
  <meta charset="utf-8" />
  <meta name="viewport" content="width=device-width,initial-scale=1" />
  <title>Apogeus — Загрузка и обновления</title>
  <style>
    body {{ font-family: system-ui, -apple-system, Segoe UI, sans-serif; max-width: 720px; margin: 2rem auto; padding: 0 1rem; color: #1a242c; background: #f5f7f9; line-height: 1.5; }}
    h1 {{ margin-bottom: 0.25rem; }}
    .meta {{ color: #526370; margin-top: 0; }}
    .notes {{ background: #fff; border-left: 3px solid #365d74; padding: 0.75rem 1rem; border-radius: 6px; }}
    .card {{ background: #fff; border: 1px solid #d9e1e7; border-radius: 12px; padding: 1rem 1.25rem; margin: 1rem 0; }}
    .btn {{ display: inline-block; padding: 0.6rem 1.1rem; border-radius: 8px; text-decoration: none; font-weight: 600; }}
    .btn.primary {{ background: #365d74; color: #fff; }}
    a {{ color: #2b546b; }}
    ul {{ padding-left: 1.2rem; }}
  </style>
</head>
<body>
  <h1>Apogeus</h1>
  <p class="meta">Актуальная версия: <strong>{title_ver}</strong> · {html.escape(origin)}</p>
  {notes_html}
  {"".join(cards) if cards else '<div class="card"><p>Релизы пока не опубликованы.</p></div>'}
  {certs_html}
</body>
</html>"""


def register_release_routes(api: web.Application, releases_dir: Path) -> None:
    async def index(req: web.Request) -> web.Response:
        manifest = _read_manifest(releases_dir)
        return web.Response(
            text=render_index(_origin(req), releases_dir, manifest),
            content_type="text/html",
            charset="utf-8",
            headers={"Cache-Control": "no-store"},
        )

    async def latest(req: web.Request) -> web.Response:
        manifest = _read_manifest(releases_dir)
        if manifest is None:
            return web.json_response({"error": {"code": "not_found"}}, status=404)
        origin = _origin(req)
        payload = json.loads(json.dumps(manifest))
        artifacts = payload.get("artifacts")
        if isinstance(artifacts, dict):
            win = artifacts.get("windows")
            if isinstance(win, dict) and win.get("filename"):
                win["url"] = f"{origin}/releases/{quote(str(win['filename']), safe='')}"
                win["appinstaller_url"] = f"{origin}/releases/Apogeus.appinstaller"
            and_art = artifacts.get("android")
            if isinstance(and_art, dict) and and_art.get("filename"):
                and_art["url"] = f"{origin}/releases/{quote(str(and_art['filename']), safe='')}"
        return web.json_response(payload, headers={"Cache-Control": "no-store"})

    async def appinstaller(req: web.Request) -> web.Response:
        manifest = _read_manifest(releases_dir)
        xml = render_appinstaller(_origin(req), manifest) if manifest else None
        if not xml:
            return web.Response(status=404, text="Not found")
        return web.Response(
            text=xml,
            content_type="application/appinstaller",
            charset="utf-8",
            headers={"Cache-Control": "no-store"},
        )

    async def download(req: web.Request) -> web.StreamResponse:
        name = req.match_info["name"]
        if not SAFE_NAME.fullmatch(name):
            return web.Response(status=404, text="Not found")
        ext = Path(name).suffix.lower()
        if ext not in ALLOWED_EXTS:
            return web.Response(status=404, text="Not found")
        root = releases_dir.resolve()
        target = (root / name).resolve()
        if target.parent != root or not target.is_file():
            return web.Response(status=404, text="Not found")
        content_types = {
            ".msix": "application/msix",
            ".apk": "application/vnd.android.package-archive",
            ".cer": "application/pkix-cert",
            ".json": "application/json",
        }
        return web.FileResponse(
            target,
            headers={
                "Content-Type": content_types[ext],
                "Content-Disposition": f"attachment; filename*=UTF-8''{quote(name, safe='')}",
            },
        )

    api.router.add_get("/releases", index)
    api.router.add_get("/releases/", index)
    api.router.add_get("/releases/latest.json", latest)
    api.router.add_get("/releases/Apogeus.appinstaller", appinstaller)
    api.router.add_get("/releases/{name}", download)
