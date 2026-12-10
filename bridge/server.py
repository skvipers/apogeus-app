"""Owner API with LocuGard or local development authentication."""

import asyncio
from datetime import date
import hashlib
import hmac
import json
from pathlib import PureWindowsPath
from urllib.parse import quote

from aiohttp import web

from .releases import register_release_routes
from .store import Fault, get, require

LIMIT = 1024 * 1024
TYPES = ["image/jpeg", "image/png", "text/plain", "application/pdf"]
MAX_SEQ = 2**63 - 1


def number(value):
    require(
        isinstance(value, str)
        and value.isascii()
        and value.isdecimal()
        and len(value) <= 19
    )
    n = int(value)
    require(n <= MAX_SEQ)
    return n


def application(core, token=None, *, locugard=None, releases_dir=None):
    if locugard is not None and token is not None:
        raise ValueError("Select one authentication mode")
    if locugard is None and (not token or len(token) < 32 or not token.isascii()):
        raise ValueError("Owner API token must contain at least 32 ASCII characters")
    store = core.store
    if releases_dir is None and hasattr(core, "cfg") and hasattr(core.cfg, "data_dir"):
        releases_dir = core.cfg.data_dir / "releases"

    @web.middleware
    async def guard(req, handler):
        if req.method in ("GET", "HEAD") and (
            req.path == "/releases" or req.path.startswith("/releases/")
        ):
            return await handler(req)
        try:
            if locugard is not None:
                req["identity"] = await locugard.verify(req, touch=req.path != "/api/v1/appearance")
            else:
                require(
                    hmac.compare_digest(req.headers.get("Authorization", "").encode(),
                                        ("Bearer " + token).encode()),
                    401, "unauthorized",
                )
                req["identity"] = {"account_id": "local-owner", "device_id": "integration"}
            return await handler(req)
        except Fault as e:
            return web.json_response(
                {"error": {"code": e.code, "message": e.code}}, status=e.status
            )
        except (UnicodeError, ValueError):
            return web.json_response(
                {"error": {"code": "invalid_value", "message": "invalid_value"}},
                status=422,
            )

    sockets = set()

    async def events(req):
        after = number(req.query.get("after"))
        ws = web.WebSocketResponse(heartbeat=15)
        await ws.prepare(req)
        sockets.add(ws)
        closing_from_publisher = False

        async def publish():
            nonlocal after, closing_from_publisher
            recheck = asyncio.get_running_loop().time() + 2
            while not ws.closed:
                if locugard and asyncio.get_running_loop().time() >= recheck:
                    try:
                        await locugard.verify(req, touch=False)
                    except Fault:
                        closing_from_publisher = True
                        await ws.close(code=1008)
                        return
                    recheck = asyncio.get_running_loop().time() + 2
                with store.tx() as db:
                    last = db.execute(
                        "SELECT coalesce(max(seq),0) FROM events"
                    ).fetchone()[0]
                    rows = db.execute(
                        "SELECT seq,v FROM events WHERE seq>? ORDER BY seq LIMIT 128",
                        (after,),
                    ).fetchall()
                if after > last or (rows and rows[0][0] != after + 1):
                    await ws.send_json({"type": "resync_required"})
                    closing_from_publisher = True
                    await ws.close()
                    return
                for seq, value in rows:
                    await ws.send_json(dict(cursor=str(seq), **json.loads(value)))
                    after = seq
                if len(rows) < 128:
                    await asyncio.sleep(0.15)

        task = asyncio.create_task(publish())
        try:
            async for _ in ws:
                pass
        finally:
            sockets.discard(ws)
            if not closing_from_publisher:
                task.cancel()
            await asyncio.gather(task, return_exceptions=True)
        return ws

    async def read(req):
        path = req.match_info["path"]
        if path == "appearance":
            provider = core.registry.providers.get("appearance")
            return web.json_response(await asyncio.to_thread(provider) if provider else {})
        if path == "appearance/themes":
            provider = core.registry.providers.get("appearance_themes")
            require(provider is not None, 404, "appearance_unavailable")
            return web.json_response(await asyncio.to_thread(provider))
        if path == "calendar":
            start, end = (date.fromisoformat(req.query.get(key, "")) for key in ("from", "to"))
            require(0 <= (end - start).days < 42)
            registry = getattr(core, "registry", None)
            services = sorted(
                name for name in getattr(registry, "services", {})
                if name.startswith("calendar_view.")
            )
            require(services, 404, "calendar_unavailable")

            def calendar_view():
                calendars, entries = [], []
                for service in services:
                    source = registry.call_service(service, start, end)
                    require(source is not None, 503, "calendar_unavailable")
                    calendars.extend(source["calendars"])
                    entries.extend(source["events"])
                entries.sort(key=lambda event: (event["start"], event["calendar_id"], event["id"]))
                return dict(calendars=calendars, events=entries[:5000], truncated=len(entries) > 5000)

            return web.json_response(await asyncio.to_thread(calendar_view))
        if path == "events":
            return await events(req)
        with store.tx() as db:
            settings = json.loads(
                db.execute("SELECT v FROM meta WHERE k='settings'").fetchone()[0]
            )
            if path == "session":
                data = dict(
                    **store.ids,
                    role="owner",
                    account_id=req["identity"]["account_id"],
                    device_id=req["identity"]["device_id"],
                    assistant_name=settings["effective_assistant_name"],
                    max_upload_bytes=LIMIT,
                    accepted_mime_types=TYPES,
                )
            elif path == "devices":
                data = {
                    "devices": [
                        dict(
                            device_id=req["identity"]["device_id"],
                            label="Локальное подключение",
                            current=True,
                        )
                    ]
                }
            elif path == "settings":
                data = core.settings_view(db) if hasattr(core, "settings_view") else settings
            elif path == "snapshot":
                cursor = db.execute(
                    "SELECT coalesce(max(seq),0) FROM events"
                ).fetchone()[0]
                data = dict(
                    **store.page(db, MAX_SEQ),
                    cursor=str(cursor),
                    settings=settings,
                    actions=[
                        json.loads(v)
                        for v, in db.execute(
                            "SELECT v FROM actions WHERE json_extract(v,'$.state')='pending'"
                        )
                    ],
                )
            elif path == "messages":
                data = store.page(db, number(req.query.get("before", str(MAX_SEQ))))
            elif path.startswith("attachments/") and path.endswith("/content"):
                fid = path[12:-8]
                meta = get(db, "files", fid)
                body = db.execute(
                    "SELECT body FROM files WHERE id=?", (fid,)
                ).fetchone()[0]
                return web.Response(
                    body=body,
                    content_type=meta["mime_type"],
                    headers={
                        "Content-Disposition": "attachment; filename*=UTF-8''"
                        + quote(meta["name"], safe="")
                    },
                )
            else:
                raise Fault(404, "not_found")
        return web.json_response(data)

    async def write(req):
        path = req.match_info["path"]
        key = req.headers.get("Idempotency-Key")
        require(key and len(key) <= 256)
        body = b""
        if path == "attachments" and req.method == "POST":
            require(req.content_type == "multipart/form-data", 415, "unsupported_type")
            parts = await req.multipart()
            part = await parts.next()
            require(part and part.name == "file" and part.filename)
            name = part.filename
            require(
                name == PureWindowsPath(name).name
                and name not in (".", "..")
                and ":" not in name
            )
            mime = part.headers.get("Content-Type")
            require(mime in TYPES, 415, "unsupported_type")
            buf = bytearray()
            while chunk := await part.read_chunk():
                buf.extend(chunk)
                require(len(buf) <= LIMIT, 413, "too_large")
            require(await parts.next() is None)
            body = bytes(buf)
            p = dict(name=name, mime=mime)
        else:
            p = await req.json()
            require(isinstance(p, dict))
        if path == "appearance/themes" and req.method == "PUT":
            provider = core.registry.providers.get("appearance_themes")
            require(provider is not None, 404, "appearance_unavailable")
            require(set(p) == {"name"} and isinstance(p["name"], str))
            result = await asyncio.to_thread(provider, p["name"])
            require(result is not None, 404, "theme_not_found")
            return web.json_response(result)
        signature = hashlib.sha256(
            json.dumps([req.method, path, p], sort_keys=True).encode() + body
        ).hexdigest()

        def commit():
            with store.tx() as db:
                row = db.execute(
                    "SELECT signature,status,v FROM requests WHERE k=?", (key,)
                ).fetchone()
                if row:
                    require(signature == row[0], 409, "key_conflict")
                    require(row[1] != 0, 409, "decision_interrupted")
                    return row[1], json.loads(row[2])
                status = 200
                if req.method == "POST" and path == "attachments":
                    status, result = 201, store.file(db, p["name"], p["mime"], body)
                elif req.method == "POST" and path == "messages":
                    text, ids, parent = (
                        p.get("text", ""),
                        p.get("attachment_ids", []),
                        p.get("reply_to"),
                    )
                    require(
                        isinstance(text, str)
                        and isinstance(ids, list)
                        and all(isinstance(i, str) for i in ids)
                        and (text.strip() or ids)
                    )
                    if parent is not None:
                        require(isinstance(parent, str))
                        get(db, "messages", parent)
                    result = store.message(
                        db,
                        "owner",
                        text,
                        "app",
                        files=[get(db, "files", i) for i in ids],
                        parent=parent,
                        key=key,
                    )
                    db.execute(
                        "INSERT INTO jobs(id,state) VALUES (?,'queued')",
                        (result["id"],),
                    )
                    status = 201
                elif (
                    req.method == "PUT"
                    and path.startswith("messages/")
                    and path.endswith("/reaction")
                ):
                    require(
                        "emoji" in p
                        and (p["emoji"] is None or isinstance(p["emoji"], str))
                    )
                    result = get(db, "messages", path[9:-9])
                    result["reaction"] = p["emoji"]
                    store.update(db, result)
                elif req.method == "PATCH" and path == "settings":
                    result = core.patch(db, p)
                elif req.method == "POST" and path == "memory":
                    result = core.memory_add(p.get("layer"), p.get("text"))
                elif req.method == "POST" and path == "memory/delete":
                    result = core.memory_delete(p.get("layer"), p.get("text"))
                elif (
                    req.method == "POST"
                    and path.startswith("modules/")
                    and path.endswith("/enabled")
                ):
                    result = core.module_set_enabled(path[8:-8], p.get("enabled"))
                elif (
                    req.method == "POST"
                    and path.startswith("modules/")
                    and path.endswith("/config")
                ):
                    result = core.module_save_config(path[8:-7], p.get("config"))
                elif (
                    req.method == "POST"
                    and path.startswith("actions/")
                    and path.endswith("/decision")
                ):
                    result = get(db, "actions", path[8:-9])
                    # Reserve the key before an external side effect; an interrupted
                    # decision must never be invoked again on recovery.
                    status = 0
                else:
                    raise Fault(404, "not_found")
                db.execute(
                    "INSERT INTO requests VALUES (?,?,?,?)",
                    (key, signature, status, json.dumps(result)),
                )
            if status == 0:
                try:
                    state, text = core.decision(result, p.get("choice"))
                except Fault:
                    with store.tx() as db:
                        db.execute("DELETE FROM requests WHERE k=?", (key,))
                    raise
                with store.tx() as db:
                    core.action(db, result, state)
                    if text:
                        store.message(
                            db, "assistant", text, "core", parent=result["message_id"]
                        )
                    db.execute(
                        "UPDATE requests SET status=200,v=? WHERE k=?",
                        (json.dumps(result), key),
                    )
                status = 200
            return status, result

        if (
            path in ("settings", "memory", "memory/delete")
            or path.startswith("actions/")
            or path.startswith("modules/")
        ):
            status, result = await asyncio.wrap_future(core.schedule(commit))
        else:
            status, result = await asyncio.to_thread(commit)
        return web.json_response(result, status=status)

    api = web.Application(middlewares=[guard], client_max_size=LIMIT + 65536)

    async def shutdown(_):
        await asyncio.gather(*(ws.close(code=1001) for ws in tuple(sockets)))

    api.on_shutdown.append(shutdown)
    if releases_dir is not None:
        register_release_routes(api, releases_dir)
    api.router.add_get("/api/v1/{path:.*}", read)
    for method in ("POST", "PUT", "PATCH"):
        api.router.add_route(method, "/api/v1/{path:.*}", write)
    return api
