# 1. Backend
cd E:\FYP\FYP_Project\api
.venv\Scripts\python -m uvicorn app.main:app --port 8000


# 2. Tunnel (the tablet's app reaches the backend through this)
E:\FYP\tools\ngrok.exe http 127.0.0.1:8000


# 3. Therapist portal
cd E:\FYP\FYP_Project\therapist-portal
npm run dev