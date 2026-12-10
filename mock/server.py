"""Local development implementation of Apogeus API v1."""
import argparse
import asyncio
import hashlib
import json
from collections import deque
from copy import deepcopy
from datetime import datetime, timedelta, timezone
from uuid import uuid4

from aiohttp import web

LIMIT = 1024 * 1024
MIMES = ["image/png", "image/jpeg", "text/plain", "application/pdf"]


def now():
    return datetime.now(timezone.utc)


class Fault(Exception):
    def __init__(self, status, code):
        self.status, self.code = status, code


def require(condition, status=422, code="invalid_value"):
    if not condition:
        raise Fault(status, code)


def lookup(table, key):
    require(isinstance(key, str) and key in table, 404, "not_found")
    return table[key]


class Mock:
    def __init__(self, delay):
        self.delay = delay
        self.settings = dict(revision=1, assistant_name="Omi", effective_assistant_name="Omi",
                             apply_state="applied", style="neutral", available_styles=["neutral", "brief"],
                             memory_summary="Память пуста", modules=[], system_status="online")
        self.messages, self.files, self.actions, self.keys = {}, {}, {}, {}
        # A previous process's checkpoint must trigger a fresh snapshot.
        self.cursor = uuid4().int
        self.journal = deque(maxlen=128)
        self.listeners = set()
        self.timers = set()

    def emit(self, kind, obj):
        self.cursor += 1
        self.journal.append(dict(cursor=str(self.cursor), type=kind, data=deepcopy(obj)))
        for signal in self.listeners:
            signal.set()

    def page(self, before):
        rows = [m for m in self.messages.values() if m["seq"] < before]
        return dict(messages=rows[-50:], next_before=str(rows[-50]["seq"]) if len(rows) > 50 else None)

    def message(self, role, text, origin, attachments=(), reply_to=None, key=None, action_ids=(), status=None):
        mid = str(uuid4())
        msg = dict(id=mid, conversation_id="owner-chat", seq=len(self.messages)+1, role=role,
                   origin=origin, text=text, attachments=list(attachments), reply_to=reply_to,
                   reaction=None, action_ids=list(action_ids), status=status or ("accepted" if role=="owner" else "complete"),
                   created_at=now().isoformat(), client_key=key)
        self.messages[mid] = msg
        self.emit("message.created", msg)
        return msg

    def later(self, callback):
        def run():
            self.timers.discard(timer)
            callback()
        timer=asyncio.get_running_loop().call_later(self.delay,run)
        self.timers.add(timer)

    def answer(self, msg):
        approval = msg["text"] == "/approve"
        if not approval and msg["origin"]=="app":
            reply=self.message("assistant","",msg["origin"],reply_to=msg["id"],status="streaming")
            chunks=iter(("Получено: ",msg["text"] or "вложение"))
            def advance():
                chunk=next(chunks,None)
                if chunk is None:
                    reply["status"]="complete"
                    self.emit("message.updated",reply)
                    return
                reply["text"]+=chunk
                self.emit("message.delta",dict(id=reply["id"],delta=chunk))
                self.later(advance)
            advance()
            return
        aid = str(uuid4())
        reply = self.message("assistant", "Подтвердите отправку отчёта" if approval else
                             "Получено: " + (msg["text"] or "вложение"), msg["origin"],
                             reply_to=msg["id"], action_ids=[aid] if approval else [])
        if approval:
            action = dict(id=aid, message_id=reply["id"], description=reply["text"], risk="high",
                          choices=["once","cancel"], expires_at=(now()+timedelta(days=1)).isoformat(), state="pending")
            self.actions[aid] = action
            self.emit("action.updated", action)

    async def events(self, req):
        try:
            cursor = int(req.query["after"])
        except (KeyError, ValueError):
            raise Fault(422, "invalid_cursor")
        ws = web.WebSocketResponse(heartbeat=15)
        await ws.prepare(req)
        signal = asyncio.Event()
        self.listeners.add(signal)
        async def publish():
            nonlocal cursor
            while True:
                if not max(0,self.cursor-len(self.journal)) <= cursor <= self.cursor:
                    await ws.send_json(dict(type="resync_required"))
                    await ws.close()
                    return
                signal.clear()
                for event in list(self.journal):
                    if int(event["cursor"]) > cursor:
                        await ws.send_json(event)
                        cursor = int(event["cursor"])
                await signal.wait()
        task = asyncio.create_task(publish())
        try:
            async for _ in ws:
                pass
        finally:
            self.listeners.discard(signal)
            task.cancel()
            await asyncio.gather(task, return_exceptions=True)
        return ws

    async def handle(self, req):
        path = req.path.removeprefix("/api/v1/")
        if req.method == "GET":
            if path == "events":
                return await self.events(req)
            if path == "session":
                data = dict(account_id="owner",device_id="local",role="owner",instance_id="mock-instance",
                            assistant_id="mock-assistant",assistant_name=self.settings["effective_assistant_name"],
                            conversation_id="owner-chat",max_upload_bytes=LIMIT,accepted_mime_types=MIMES)
            elif path == "settings":
                data = self.settings
            elif path == "snapshot":
                data = dict(**self.page(float("inf")), cursor=str(self.cursor), settings=self.settings,
                            actions=[a for a in self.actions.values() if a["state"]=="pending"])
            elif path == "devices":
                data = dict(devices=[dict(device_id="local",label="Mock",current=True)])
            elif path == "messages":
                before = req.query.get("before", str(len(self.messages)+1))
                require(before.isascii() and before.isdecimal() and len(before)<20)
                data = self.page(int(before))
            elif path.startswith("attachments/") and path.endswith("/content"):
                meta, body = lookup(self.files,path[12:-8])
                from urllib.parse import quote
                return web.Response(body=body,content_type=meta["mime_type"],headers={
                    "Content-Disposition":"attachment; filename*=UTF-8''"+quote(meta["name"], safe="")})
            else:
                raise Fault(404,"not_found")
            return web.json_response(data)
        key = req.headers.get("Idempotency-Key")
        require(bool(key))
        if path == "attachments" and req.method == "POST":
            require(req.content_type=="multipart/form-data",415,"unsupported_type")
            reader = await req.multipart()
            field = await reader.next()
            require(field and field.name=="file" and field.filename)
            mime = field.headers.get("Content-Type")
            require(mime in MIMES,415,"unsupported_type")
            body = bytearray()
            while chunk := await field.read_chunk():
                body.extend(chunk)
                require(len(body)<=LIMIT,413,"too_large")
            require(await reader.next() is None)
            payload = dict(name=field.filename,mime_type=mime,size_bytes=len(body))
            digest = hashlib.sha256(body).hexdigest()
        else:
            payload = await req.json() if req.can_read_body else {}
            require(isinstance(payload,dict))
            digest = ""
        signature = (req.method,path,json.dumps(payload,sort_keys=True),digest)
        if key in self.keys:
            old, status, result = self.keys[key]
            require(signature==old,409,"key_conflict")
        else:
            if req.headers.get("X-Mock-Failure")=="before":
                raise Fault(503,"mock_unavailable")
            if path=="attachments" and req.method=="POST":
                result = dict(**payload,id=str(uuid4()))
                self.files[result["id"]] = result,bytes(body)
                status = 201
            else:
                status,result = self.write(req.method,path,payload,key)
            result = deepcopy(result)
            self.keys[key] = signature,status,result
            if req.headers.get("X-Mock-Failure")=="after":
                raise Fault(503,"mock_response_lost")
        return web.json_response(result,status=status)

    def write(self, method,path,p,key):
        if method=="POST" and path in ("messages","mock/telegram"):
            text,ids,parent = p.get("text",""),p.get("attachment_ids",[]),p.get("reply_to")
            require(isinstance(text,str) and isinstance(ids,list) and (text.strip() or ids))
            if parent is not None:
                lookup(self.messages,parent)
            msg = self.message("owner",text,"app" if path=="messages" else "telegram",
                               [lookup(self.files,i)[0] for i in ids],parent,key)
            self.later(lambda: self.answer(msg))
            return 201,msg
        if method=="PUT" and path.startswith("messages/") and path.endswith("/reaction"):
            msg = lookup(self.messages,path[9:-9])
            require("emoji" in p and (p["emoji"] is None or isinstance(p["emoji"],str)))
            msg["reaction"] = p["emoji"]
            self.emit("message.updated",msg)
            return 200,msg
        if method=="PATCH" and path=="settings":
            s = self.settings
            require(p.get("revision")==s["revision"],409,"revision_conflict")
            require(set(p)<= {"revision","assistant_name","style"} and len(p)>1)
            name,style = p.get("assistant_name",s["assistant_name"]),p.get("style",s["style"])
            require(isinstance(name,str) and name.strip() and style in s["available_styles"])
            s.update(assistant_name=name,style=style,revision=s["revision"]+1,
                     apply_state="applied" if name==s["effective_assistant_name"] else "pending_restart")
            self.emit("settings.updated",s)
            return 200,s
        if method=="POST" and path=="mock/restart":
            s = self.settings
            s.update(effective_assistant_name=s["assistant_name"],apply_state="applied",revision=s["revision"]+1)
            self.emit("settings.updated",s)
            return 200,s
        if method=="POST" and path.startswith("actions/") and path.endswith("/decision"):
            a = lookup(self.actions,path[8:-9])
            if a["state"]=="pending" and now()>=datetime.fromisoformat(a["expires_at"]):
                a.update(state="expired",choices=[])
                self.emit("action.updated",a)
            require(a["state"]!="expired",410,"expired")
            require(a["state"]=="pending",409,"already_decided")
            require(p.get("choice") in a["choices"])
            a.update(state="cancelled" if p["choice"]=="cancel" else "approved",choices=[])
            self.emit("action.updated",a)
            if a["state"]=="approved":
                self.message("assistant","Тестовое действие выполнено","core")
            return 200,a
        raise Fault(404,"not_found")


@web.middleware
async def errors(req, handler):
    try:
        return await handler(req)
    except Fault as exc:
        status,code = exc.status,exc.code
    except (ValueError, UnicodeError):
        status,code = 422,"invalid_value"
    return web.json_response({"error":{"code":code,"message":code}},status=status)


def app(delay=0.3):
    server = Mock(delay)
    application = web.Application(middlewares=[errors])
    application.router.add_route("*","/api/v1/{path:.*}",server.handle)
    async def cleanup(_):
        for timer in server.timers:
            timer.cancel()
    application.on_cleanup.append(cleanup)
    return application


if __name__=="__main__":
    parser = argparse.ArgumentParser()
    parser.add_argument("--port",type=int,default=8765)
    parser.add_argument("--delay",type=float,default=0.3)
    args = parser.parse_args()
    web.run_app(app(args.delay),host="127.0.0.1",port=args.port)
