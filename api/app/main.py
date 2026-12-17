import logging
import os
import time
from contextlib import asynccontextmanager
from datetime import datetime, timedelta, timezone

from fastapi import Depends, FastAPI, Request
from fastapi.middleware.cors import CORSMiddleware

from .config import get_settings
from . import appointments as appointments_logic
from . import licenses, protect, reliability, security, topics
from .routers import admin, appointments, auth_mfa, clients, journals, notebooks, profile, therapists, users, voice, webhooks

log = logging.getLogger("empathos")


@asynccontextmanager
async def lifespan(app: FastAPI):
    # Scheduled jobs run in-process (design doc v2, section 7.2: APScheduler, not
    # Cloud Functions). Run exactly one backend instance with RUN_SCHEDULER on.
    scheduler = None
    if os.getenv("RUN_SCHEDULER", "true").lower() == "true":
        from apscheduler.schedulers.background import BackgroundScheduler

        scheduler = BackgroundScheduler(timezone="Asia/Karachi")
        scheduler.add_job(profile.extend_all_slots, "cron", hour=0, minute=15, id="extend_slots",
                          misfire_grace_time=3600, coalesce=True)
        scheduler.add_job(appointments_logic.tick, "interval", minutes=1, id="appointment_ticker",
                          max_instances=1, coalesce=True)
        scheduler.add_job(appointments_logic.send_reminders, "interval", minutes=5, id="reminders",
                          max_instances=1, coalesce=True)
        scheduler.add_job(reliability.refresh_all, "cron", hour=0, minute=30, id="reliability",
                          misfire_grace_time=3600, coalesce=True)
        # Hourly, and soon after starting: a server that was off overnight still catches it.
        scheduler.add_job(licenses.check_all, "interval", hours=1, id="licenses", max_instances=1, coalesce=True,
                          next_run_time=datetime.now(timezone.utc) + timedelta(seconds=20))
        scheduler.add_job(topics.sweep, "interval", minutes=get_settings().journal_sweep_minutes, id="journal_topics",
                          max_instances=1, coalesce=True)
        scheduler.start()
        log.info("scheduler started")
    yield
    if scheduler:
        scheduler.shutdown(wait=False)


# /docs lists every endpoint, so it is off unless API_DOCS=true.
_docs = {} if get_settings().api_docs else {"docs_url": None, "redoc_url": None, "openapi_url": None}
app = FastAPI(title="EmpathOS API", version="0.3.0", lifespan=lifespan, dependencies=[Depends(protect.safe_ids)], **_docs)

app.add_middleware(protect.Protect)  # before CORS, so the portal can read a refusal

app.add_middleware(
    CORSMiddleware,
    allow_origins=get_settings().cors_origin_list,
    allow_credentials=False,
    allow_methods=["*"],
    allow_headers=["Authorization", "Content-Type"],
)

@app.middleware("http")
async def timing(request: Request, call_next):
    """How long each request took, split into the sign-in check and the rest
    (Server-Timing: the browser's Network tab shows it). After any change, the
    person's remembered sign-in checks are dropped, so the next read sees it."""
    started = time.perf_counter()
    response = await call_next(request)
    total = (time.perf_counter() - started) * 1000
    auth = getattr(request.state, "auth_ms", None)
    parts = [f"auth;dur={auth:.0f};desc=\"sign-in check\""] if auth is not None else []
    parts.append(f"app;dur={total - (auth or 0):.0f};desc=\"the rest\"")
    parts.append(f"total;dur={total:.0f}")
    response.headers["Server-Timing"] = ", ".join(parts)
    response.headers["Timing-Allow-Origin"] = "*"
    if request.method != "GET":
        if request.url.path.startswith("/admin"):
            security.forget()  # an admin change (verify, suspend) can affect anyone
        else:
            security.forget(getattr(request.state, "uid", None) or "-")
    if total > 1500:
        log.info("slow: %s %s %.0f ms (sign-in check %s ms)", request.method, request.url.path, total,
                 "-" if auth is None else f"{auth:.0f}")
    return response


app.include_router(auth_mfa.router)
app.include_router(therapists.router)
app.include_router(profile.router)
app.include_router(users.router)
app.include_router(appointments.router)
app.include_router(notebooks.router)
app.include_router(clients.router)
app.include_router(journals.router)
app.include_router(voice.router)
app.include_router(admin.router)
app.include_router(webhooks.router)


@app.get("/health")
def health():
    return {"ok": True}
