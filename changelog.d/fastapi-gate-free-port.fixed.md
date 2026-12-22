- The FastAPI scaffold's verification gate now starts the app on a free port instead of 8000, so another
  server can no longer answer its `/health` probe, and it prints `GATE FAILED` when the app does not answer.
