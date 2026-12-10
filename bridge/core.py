"""Owner channel integrated with the ordinary Apogeus main loop."""

import json
import mimetypes
import os
import queue
import re
import threading
import time
from concurrent.futures import Future
from datetime import datetime, timezone
from pathlib import Path

import tomlkit
from apogeus.app import App
from apogeus.assistant import Reply
from apogeus.config import Config
from apogeus.modules import Manifest
from apogeus.telegram import ReplyText, reply_context

from .store import Store, get, require


class StreamingReply:
    """Publish a plain-text prefix; the assistant owns the canonical final Reply."""

    def __init__(self, store, parent):
        self.store = store
        self.parent = parent
        self.id = None
        self.pending = ""
        self.last_write = 0
        self.blocked = False

    def append(self, chunk):
        if self.blocked or not chunk:
            return
        # Directives and fenced artifacts are interpreted/removed by Assistant._finish.
        marker = re.search(r"[@`]", chunk)
        if marker:
            chunk = chunk[: marker.start()]
            self.blocked = True
        self.pending += chunk
        now = time.monotonic()
        if not self.pending or (
            self.id and now - self.last_write < 0.12 and len(self.pending) < 2048
        ):
            return
        with self.store.tx() as db:
            if self.id is None:
                self.id = self.store.message(
                    db, "assistant", "", "app", parent=self.parent, status="streaming"
                )["id"]
            partial = get(db, "messages", self.id)
            partial["text"] += self.pending
            db.execute(
                "UPDATE messages SET v=? WHERE id=?", (json.dumps(partial), self.id)
            )
            self.store.emit(db, "message.delta", {"id": self.id, "delta": self.pending})
        self.last_write = now
        self.pending = ""


class ChannelApp(App):
    def __init__(self, home, **kwargs):
        super().__init__(home, **kwargs)
        self.store = Store(self.cfg.data_dir / "state" / "owner_api.sqlite3")
        self.calls = queue.Queue(maxsize=64)
        self.telegram_parent = None
        with self.store.tx() as db:
            for (mid,) in db.execute(
                "SELECT id FROM jobs WHERE state='running'"
            ).fetchall():
                m = get(db, "messages", mid)
                m["status"] = "failed"
                self.store.update(db, m)
            for (v,) in db.execute(
                "SELECT v FROM messages WHERE json_extract(v,'$.status')='streaming'"
            ).fetchall():
                partial = json.loads(v)
                partial["status"] = "failed"
                self.store.update(db, partial)
            db.execute("DELETE FROM jobs WHERE state='running'")
            if not db.execute(
                "SELECT 1 FROM meta WHERE k='history_imported'"
            ).fetchone():
                for row in self.assistant.history(0):
                    if (
                        isinstance(row, dict)
                        and row.get("role") in ("owner", "assistant")
                        and isinstance(row.get("text"), str)
                    ):
                        self.store.message(
                            db,
                            row["role"],
                            row["text"],
                            "core",
                            created=(
                                datetime.fromtimestamp(
                                    row["ts"], timezone.utc
                                ).isoformat()
                                if isinstance(row.get("ts"), (int, float))
                                else None
                            ),
                        )
                db.execute("INSERT INTO meta VALUES ('history_imported','1')")
            self.reconcile(db)
            self.settings(db)
        self.api_decision = False
        self.permissions.confirm = self.observe_decisions(
            self.permissions.confirm, "approved"
        )
        self.permissions.reject = self.observe_decisions(
            self.permissions.reject, "cancelled"
        )
        self.delivery = threading.local()
        self.record_initiative = self.assistant.record_initiative
        deliver_notification = self.notifier._deliver

        def notification(text, buttons):
            self.delivery.buttons = buttons
            try:
                return deliver_notification(text, buttons)
            finally:
                self.delivery.buttons = None

        self.notifier._deliver = notification

        def initiative(text):
            self.record_initiative(text)
            if getattr(self.delivery, "report", False):
                return
            with self.store.tx() as db:
                self.capture(
                    db,
                    Reply(text, buttons=getattr(self.delivery, "buttons", None) or []),
                    "core",
                )

        self.assistant.record_initiative = initiative

    def _read_json(self, path: Path):
        if not path.is_file():
            return None
        try:
            return json.loads(path.read_text(encoding="utf-8-sig"))
        except (OSError, ValueError):
            return None

    def _all_manifests(self):
        manifests = dict(self.registry.manifests)
        mod_dir = getattr(self.registry, "modules_dir", None)
        if isinstance(mod_dir, Path) and mod_dir.is_dir():
            for mf in sorted(mod_dir.glob("*/module.toml")):
                mid = mf.parent.name
                if mid not in manifests:
                    try:
                        manifests[mid] = Manifest.load(mf)
                    except Exception:
                        continue
        return dict(sorted(manifests.items()))

    def _module_details(self):
        cmds = getattr(self.registry, "commands", {}) or {}
        jobs = getattr(self.registry, "jobs", []) or []
        disabled_cfg = {
            str(x).strip()
            for x in (Config.load(self.cfg.home).get("modules.disabled") or ())
            if str(x).strip()
        }
        out = []
        for i, m in self._all_manifests().items():
            cfg_path = self.cfg.data_dir / "modules" / i / "config.json"
            cfg_data = self._read_json(cfg_path)
            loaded = i in self.registry.manifests and m.status != "deprecated"
            enabled = m.status != "deprecated" and i not in disabled_cfg
            out.append(
                dict(
                    id=i,
                    label=m.name,
                    enabled=enabled,
                    loaded=loaded,
                    pending_restart=(m.status != "deprecated" and enabled != loaded),
                    status=m.status,
                    description=getattr(m, "hypothesis", "") or "",
                    commands=sorted(
                        c.name
                        for c in cmds.values()
                        if getattr(c, "module_id", None) == i
                    ),
                    jobs=[
                        dict(name=j.name, every_s=j.every_s)
                        for j in jobs
                        if getattr(j, "module_id", None) == i
                    ],
                    config=cfg_data if isinstance(cfg_data, dict) else None,
                )
            )
        return out

    def module_set_enabled(self, module_id, enabled):
        require(
            isinstance(module_id, str)
            and re.fullmatch(r"[a-z][a-z0-9_]{1,31}", module_id)
            and isinstance(enabled, bool)
        )
        manifests = self._all_manifests()
        require(module_id in manifests, 404, "not_found")
        require(manifests[module_id].status != "deprecated", 409, "module_deprecated")
        path = self.cfg.home / "config" / "apogeus.toml"
        path.parent.mkdir(parents=True, exist_ok=True)
        doc = (
            tomlkit.parse(path.read_text(encoding="utf-8"))
            if path.exists()
            else tomlkit.document()
        )
        if "modules" not in doc:
            doc["modules"] = tomlkit.table()
        current = {
            str(x).strip()
            for x in (doc["modules"].get("disabled") or ())
            if str(x).strip()
        }
        if enabled:
            current.discard(module_id)
        else:
            current.add(module_id)
        doc["modules"]["disabled"] = sorted(current)
        tmp = path.with_suffix(".api.tmp")
        tmp.write_text(tomlkit.dumps(doc), encoding="utf-8")
        tmp.replace(path)
        return dict(id=module_id, enabled=enabled, modules=self._module_details())

    def module_save_config(self, module_id, config):
        require(
            isinstance(module_id, str)
            and re.fullmatch(r"[a-z][a-z0-9_]{1,31}", module_id)
            and isinstance(config, dict)
        )
        require(module_id in self._all_manifests(), 404, "not_found")
        cfg_path = self.cfg.data_dir / "modules" / module_id / "config.json"
        cfg_path.parent.mkdir(parents=True, exist_ok=True)
        tmp = cfg_path.with_suffix(".api.tmp")
        tmp.write_text(
            json.dumps(config, ensure_ascii=False, indent=2) + "\n", encoding="utf-8"
        )
        tmp.replace(cfg_path)
        return dict(id=module_id, config=config, modules=self._module_details())

    def _memory_details(self):
        return {
            "profile": [
                dict(date=d, text=t) for d, t in self.memory.entries("profile")
            ],
            "world": [dict(date=d, text=t) for d, t in self.memory.entries("world")],
            "journal": [
                dict(date=d, text=t) for d, t in self.memory.entries("journal")[-50:]
            ],
        }

    def _system_details(self):
        health = self._read_json(self.cfg.data_dir / "health.json") or {}
        deploy = self._read_json(self.cfg.home / "deploy.json") or {}
        pause = self._read_json(self.cfg.data_dir / "state" / "pause.json") or {}
        err_log = self.cfg.data_dir / "logs" / "errors.log"
        recent_errors = []
        if err_log.is_file():
            try:
                lines = [
                    ln.strip()
                    for ln in err_log.read_text(
                        encoding="utf-8", errors="replace"
                    ).splitlines()
                    if ln.strip()
                ]
                recent_errors = lines[-5:]
            except OSError:
                recent_errors = []
        return dict(
            status="degraded" if self.registry.errors else "online",
            version=health.get("version"),
            release=deploy.get("current"),
            pid=health.get("pid") or os.getpid(),
            provider=type(self.provider).__name__,
            provider_ready=health.get("provider_ready"),
            loop_ts=health.get("loop_ts"),
            telegram_enabled=bool(self.cfg.get("telegram.enabled")),
            telegram_poll_ok_at=health.get("telegram_poll_ok_at"),
            module_errors=list(self.registry.errors),
            recent_errors=recent_errors,
            paused=bool(pause.get("until") or pause.get("paused")),
        )

    def settings_view(self, db):
        s = dict(self.settings(db))
        s["memory"] = self._memory_details()
        s["modules"] = self._module_details()
        s["system"] = self._system_details()
        return s

    def memory_add(self, layer, text):
        require(layer in ("profile", "world") and isinstance(text, str) and text.strip())
        added = self.memory.add(layer, text.strip())
        return dict(layer=layer, text=added, memory=self._memory_details())

    def memory_delete(self, layer, text):
        require(
            layer in ("profile", "world", "journal")
            and isinstance(text, str)
            and text.strip()
        )
        removed = self.memory.remove(layer, text.strip())
        return dict(layer=layer, removed=bool(removed), memory=self._memory_details())

    def settings(self, db):
        names = ["brief", "neutral", "detailed"]
        name = Config.load(self.cfg.home).get("contacts.assistant_name")
        effective = self.personality.assistant_name
        s = dict(
            assistant_name=name,
            effective_assistant_name=effective,
            apply_state="applied" if name == effective else "pending_restart",
            style=names[self.personality.style()["verbosity"]],
            available_styles=names,
            memory_summary=f"Записей в профиле: {len(self.memory.entries('profile'))}",
            modules=[
                dict(id=i, label=m.name, enabled=m.status != "deprecated")
                for i, m in self.registry.manifests.items()
            ],
            system_status="degraded" if self.registry.errors else "online",
        )
        row = db.execute("SELECT v FROM meta WHERE k='settings'").fetchone()
        old = json.loads(row[0]) if row else {}
        rev = old.pop("revision", 0)
        s["revision"] = rev + int(s != old)
        if not row or s["revision"] != rev:
            db.execute(
                "INSERT OR REPLACE INTO meta VALUES ('settings',?)", (json.dumps(s),)
            )
            self.store.emit(db, "settings.updated", s)
        return s

    def patch(self, db, p):
        s = self.settings(db)
        require(s["revision"] == p.get("revision"), 409, "revision_conflict")
        require(len(p) > 1 and set(p) <= {"revision", "assistant_name", "style"})
        name = p.get("assistant_name", s["assistant_name"])
        style = p.get("style", s["style"])
        require(
            isinstance(name, str) and name.strip() and style in s["available_styles"]
        )
        if name != s["assistant_name"]:
            path = self.cfg.home / "config" / "apogeus.toml"
            path.parent.mkdir(parents=True, exist_ok=True)
            doc = (
                tomlkit.parse(path.read_text(encoding="utf-8"))
                if path.exists()
                else tomlkit.document()
            )
            if "contacts" not in doc:
                doc["contacts"] = tomlkit.table()
            doc["contacts"]["assistant_name"] = name
            tmp = path.with_suffix(".api.tmp")
            tmp.write_text(tomlkit.dumps(doc), encoding="utf-8")
            tmp.replace(path)
        if style != s["style"]:
            self.personality.set_knob(
                "verbosity", str(s["available_styles"].index(style))
            )
        return self.settings(db)

    def action(self, db, a, state):
        a.update(state=state)
        if state != "pending":
            a["choices"] = []
        db.execute(
            "INSERT OR REPLACE INTO actions VALUES (?,?)", (a["id"], json.dumps(a))
        )
        self.store.emit(db, "action.updated", a)

    def reconcile(self, db):
        live = dict(self.permissions.list_pending())
        for (v,) in db.execute(
            "SELECT v FROM actions WHERE json_extract(v,'$.state')='pending'"
        ).fetchall():
            a = json.loads(v)
            if int(a["id"]) not in live:
                self.action(db, a, "expired")

    def capture(self, db, reply, origin, parent=None, partial_id=None):
        files = [
            self.store.file(
                db,
                f.name,
                mimetypes.guess_type(f.name)[0] or "application/octet-stream",
                f.data,
            )
            for f in reply.files
        ]
        ids = {
            cb.split(":")[-1]
            for row in reply.buttons
            for _, cb in row
            if re.fullmatch(r"perm:(?:yes|no|alw):[0-9]+", cb)
        }
        ids = sorted(i for i in ids if int(i) in self.permissions.pending)
        status = "failed" if getattr(reply, "failed", False) else "complete"
        if partial_id:
            m = get(db, "messages", partial_id)
            m.update(text=reply.text, attachments=files, action_ids=ids, status=status)
            self.store.update(db, m)
        else:
            m = self.store.message(
                db,
                "assistant",
                reply.text,
                origin,
                files=files,
                parent=parent,
                actions=ids,
                status=status,
            )
        for i in ids:
            p = self.permissions.pending[int(i)]
            choices = ["once", "cancel"]
            if self.permissions.can_always(int(i)):
                choices.insert(1, "always")
            self.action(
                db,
                dict(
                    id=i,
                    message_id=m["id"],
                    description=p.description,
                    risk=self.permissions.effective_risk(p).name.lower(),
                    choices=choices,
                    expires_at=datetime.fromtimestamp(
                        p.created + self.permissions.PENDING_TTL_S, timezone.utc
                    ).isoformat(),
                ),
                "pending",
            )

    def decision(self, a, choice):
        aid = a["id"]
        require(
            a["state"] != "expired"
            and (
                a["state"] != "pending"
                or int(aid) in dict(self.permissions.list_pending())
            ),
            410,
            "expired",
        )
        require(a["state"] == "pending", 409, "already_decided")
        require(choice in a["choices"])
        require(
            choice != "always" or self.permissions.can_always(int(aid)),
            403,
            "choice_forbidden",
        )
        self.api_decision = True
        try:
            result = (
                self.permissions.reject(int(aid))
                if choice == "cancel"
                else self.permissions.confirm(int(aid), always=choice == "always")
            )
        finally:
            self.api_decision = False
        return (
            "failed"
            if result.status == "failed"
            else "cancelled" if choice == "cancel" else "approved"
        ), result.text

    def process_one(self):
        with self.store.tx() as db:
            row = db.execute(
                "SELECT id FROM jobs WHERE state='queued' ORDER BY seq LIMIT 1"
            ).fetchone()
            if not row:
                return
            mid = row[0]
            m = get(db, "messages", mid)
            db.execute("UPDATE jobs SET state='running' WHERE id=?", (mid,))
        stream = StreamingReply(self.store, mid)
        try:
            text = m["text"]
            images = []
            for f in m["attachments"]:
                with self.store.tx() as db:
                    body = db.execute(
                        "SELECT body FROM files WHERE id=?", (f["id"],)
                    ).fetchone()[0]
                self.sent_files.save_received(Path(f["name"]).name, body)
                if f["mime_type"].startswith("image/"):
                    images.append((f["mime_type"], body))
                text += f"\n[Вложение: {f['name']}]"
            if m["reply_to"]:
                with self.store.tx() as db:
                    parent = get(db, "messages", m["reply_to"])
                text = ReplyText(text)
                text.reply_context = reply_context(
                    {
                        "reply_to_message": {
                            "text": parent["text"],
                            "from": {"id": 1, "is_bot": parent["role"] == "assistant"},
                        }
                    },
                    1,
                )
            stream_args = (
                {"on_delta": stream.append}
                if hasattr(self.provider, "complete_stream")
                else {}
            )
            reply = self.assistant.handle_full(text, images=images, **stream_args)
            self.sent_files.save(reply.files)
            with self.store.tx() as db:
                self.capture(db, reply, "app", mid, stream.id)
                db.execute("DELETE FROM jobs WHERE id=?", (mid,))
        except Exception as exc:
            self.log_error("owner_api", type(exc).__name__)
            with self.store.tx() as db:
                if stream.id:
                    partial = get(db, "messages", stream.id)
                    partial["status"] = "failed"
                    self.store.update(db, partial)
                m = get(db, "messages", mid)
                m["status"] = "failed"
                self.store.update(db, m)
                db.execute("DELETE FROM jobs WHERE id=?", (mid,))

    def notify_owner(self, text, buttons=None):
        self.record_initiative(text)
        with self.store.tx() as db:
            self.capture(db, Reply(text, buttons=buttons or []), "core")

    def _deliver_report(self, tg, reply):
        # The existing report pipeline finalizes triage, PDFs and buttons before
        # calling deliver. Give it a destination even on an app-only instance.
        self.delivery.report = True
        try:
            super()._deliver_report(tg or self, reply)
        finally:
            self.delivery.report = False

    def tick(self):
        if self.notifier.send is None and not self.cfg.get("telegram.enabled"):
            self.notifier.send = self.notify_owner
        super().tick()
        if self.telegram_parent is not None:
            return
        self.pump()

    def pump(self):
        for _ in range(16):
            try:
                future, call = self.calls.get_nowait()
            except queue.Empty:
                break
            if future.set_running_or_notify_cancel():
                try:
                    future.set_result(call())
                except Exception as exc:
                    future.set_exception(exc)
        self.process_one()
        with self.store.tx() as db:
            self.reconcile(db)
            self.settings(db)

    def schedule(self, call):
        future = Future()
        require(not self.calls.full(), 429, "busy")
        self.calls.put_nowait((future, call))
        return future

    def on_owner(self, tg, text, **kwargs):
        with self.store.tx() as db:
            files = [
                self.store.file(db, "telegram-image", mime, data)
                for mime, data in getattr(text, "images", ())
            ]
            self.telegram_parent = self.store.message(
                db, "owner", str(text), "telegram", files=files
            )["id"]
        try:
            return super().on_owner(tg, text, **kwargs)
        finally:
            self.telegram_parent = None

    def deliver(self, tg, reply):
        if getattr(self.delivery, "report", False):
            with self.store.tx() as db:
                self.capture(db, reply, "core")
            if tg is self:
                self.sent_files.save(reply.files)
                return
        else:
            with self.store.tx() as db:
                self.capture(db, reply, "telegram", self.telegram_parent)
        return super().deliver(tg, reply)

    def reply_by_voice(self, tg, reply, timing=None):
        sent = super().reply_by_voice(tg, reply, timing)
        if sent and self.telegram_parent:
            with self.store.tx() as db:
                self.capture(db, reply, "telegram", self.telegram_parent)
        return sent

    def observe_decisions(self, operation, state):
        def observe(pid, *args, **kwargs):
            active = pid in dict(self.permissions.list_pending())
            outcome = operation(pid, *args, **kwargs)
            if active and not self.api_decision:
                with self.store.tx() as db:
                    row = db.execute(
                        "SELECT v FROM actions WHERE id=?", (str(pid),)
                    ).fetchone()
                    if row:
                        self.action(
                            db,
                            json.loads(row[0]),
                            "failed" if outcome.status == "failed" else state,
                        )
            return outcome

        return observe

    def on_callback(self, tg, cb, **kwargs):
        match = re.fullmatch(r"perm:(?:yes|alw|no):([0-9]+)", cb["data"])
        if match:
            with self.store.tx() as db:
                row = db.execute(
                    "SELECT v FROM actions WHERE id=?", (match[1],)
                ).fetchone()
                if row:
                    self.telegram_parent = json.loads(row[0])["message_id"]
        try:
            super().on_callback(tg, cb, **kwargs)
        finally:
            self.telegram_parent = None
