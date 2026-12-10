"""Durable channel state. Each accepted write and its replay result share a transaction."""

import json
import sqlite3
from contextlib import contextmanager
from datetime import datetime, timezone
from uuid import uuid4


class Fault(Exception):
    def __init__(self, status, code):
        self.status, self.code = status, code


def require(ok, status=422, code="invalid_value"):
    if not ok:
        raise Fault(status, code)


def utc():
    return datetime.now(timezone.utc).isoformat()


class Store:
    def __init__(self, path):
        self.path = path
        with self.tx() as db:
            db.executescript("""
                CREATE TABLE IF NOT EXISTS meta(k TEXT PRIMARY KEY,v TEXT);
                CREATE TABLE IF NOT EXISTS messages(seq INTEGER PRIMARY KEY,id TEXT UNIQUE,v TEXT);
                CREATE TABLE IF NOT EXISTS events(seq INTEGER PRIMARY KEY,v TEXT);
                CREATE TABLE IF NOT EXISTS actions(id TEXT PRIMARY KEY,v TEXT);
                CREATE TABLE IF NOT EXISTS files(id TEXT PRIMARY KEY,v TEXT,body BLOB);
                CREATE TABLE IF NOT EXISTS requests(k TEXT PRIMARY KEY,signature TEXT,status INTEGER,v TEXT);
                CREATE TABLE IF NOT EXISTS jobs(seq INTEGER PRIMARY KEY,id TEXT,state TEXT);
            """)
            for key in ("instance_id", "assistant_id", "conversation_id"):
                db.execute(
                    "INSERT OR IGNORE INTO meta VALUES (?,?)", (key, str(uuid4()))
                )
            self.ids = dict(db.execute("SELECT k,v FROM meta WHERE k LIKE '%_id'"))

    @contextmanager
    def tx(self):
        db = sqlite3.connect(self.path, timeout=10)
        try:
            db.execute("BEGIN IMMEDIATE")
            yield db
            db.commit()
        finally:
            db.close()

    @staticmethod
    def emit(db, kind, data):
        db.execute(
            "INSERT INTO events(v) VALUES (?)",
            (json.dumps(dict(type=kind, data=data)),),
        )

        # Offline clients beyond this window recover from a consistent snapshot.
        db.execute("DELETE FROM events WHERE seq <= last_insert_rowid() - 4096")

    def message(
        self,
        db,
        role,
        text,
        origin,
        *,
        files=(),
        parent=None,
        key=None,
        actions=(),
        created=None,
        status=None,
    ):
        seq = db.execute("SELECT coalesce(max(seq),0)+1 FROM messages").fetchone()[0]
        m = dict(
            id=str(uuid4()),
            conversation_id=self.ids["conversation_id"],
            seq=seq,
            role=role,
            text=text,
            origin=origin,
            attachments=list(files),
            reply_to=parent,
            client_key=key,
            action_ids=list(actions),
            status=status or ("accepted" if role == "owner" else "complete"),
            created_at=created or utc(),
            reaction=None,
        )
        db.execute("INSERT INTO messages VALUES (?,?,?)", (seq, m["id"], json.dumps(m)))
        self.emit(db, "message.created", m)
        return m

    def update(self, db, m):
        db.execute("UPDATE messages SET v=? WHERE id=?", (json.dumps(m), m["id"]))
        self.emit(db, "message.updated", m)

    @staticmethod
    def page(db, before):
        rows = [
            json.loads(v)
            for v, in db.execute(
                "SELECT v FROM messages WHERE seq<? ORDER BY seq DESC LIMIT 51",
                (before,),
            )
        ]
        return dict(
            messages=list(reversed(rows[:50])),
            next_before=str(rows[49]["seq"]) if len(rows) > 50 else None,
        )

    @staticmethod
    def file(db, name, mime, body):
        meta = dict(id=str(uuid4()), name=name, mime_type=mime, size_bytes=len(body))
        db.execute(
            "INSERT INTO files VALUES (?,?,?)", (meta["id"], json.dumps(meta), body)
        )
        return meta


def get(db, table, key):
    assert table in ("messages", "files", "actions")
    row = db.execute(f"SELECT v FROM {table} WHERE id=?", (key,)).fetchone()
    require(row, 404, "not_found")
    return json.loads(row[0])
