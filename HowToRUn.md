# 1. Backend
cd E:\FYP\FYP_Project\api
.venv\Scripts\python -m uvicorn app.main:app --port 8000


# 2. Tunnel (the tablet's app reaches the backend through this)
E:\FYP\tools\ngrok.exe http 127.0.0.1:8000


# 3. Therapist portal
cd E:\FYP\FYP_Project\therapist-portal
npm run serve
# Builds the portal and serves the fast, finished version on http://localhost:5173.
# Run it again after changing the portal's code (it does not reload by itself).
# While working on the portal's code, use "npm run dev" instead (slower, reloads on save).
# Only one of the two can run at a time: both use port 5173.