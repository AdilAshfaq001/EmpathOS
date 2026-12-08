import logging
import os
from contextlib import asynccontextmanager

from fastapi import FastAPI
from fastapi.middleware.cors import CORSMiddleware

from .config import get_settings
from . import appointments as appointments_logic
from . import reliability, topics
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
        scheduler.add_job(topics.sweep, "interval", minutes=get_settings().journal_sweep_minutes, id="journal_topics",
                          max_instances=1, coalesce=True)
        scheduler.start()
        log.info("scheduler started")
    yield
    if scheduler:
        scheduler.shutdown(wait=False)


app = FastAPI(title="EmpathOS API", version="0.3.0", lifespan=lifespan)

app.add_middleware(
    CORSMiddleware,
    allow_origins=get_settings().cors_origin_list,
    allow_credentials=False,
    allow_methods=["*"],
    allow_headers=["Authorization", "Content-Type"],
)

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
