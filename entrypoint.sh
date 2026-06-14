#!/bin/bash

echo "Waiting for database to be ready..."
python3 manage.py makemigrations
python3 manage.py migrate
python3 manage.py collectstatic --noinput
# Initial admin user. Credentials come from env (see .env.prod.example); falls back
# to upstream defaults (admin/admin) when unset. "|| true" so a restart — where the
# user already exists — does not abort before gunicorn starts.
python3 manage.py createhorillauser \
  --first_name "${ADMIN_FIRST_NAME:-admin}" \
  --last_name "${ADMIN_LAST_NAME:-admin}" \
  --username "${ADMIN_USERNAME:-admin}" \
  --password "${ADMIN_PASSWORD:-admin}" \
  --email "${ADMIN_EMAIL:-admin@example.com}" \
  --phone "${ADMIN_PHONE:-1234567890}" || true

# gthread + threads gives request concurrency (parallel static/asset serving) without
# multiple processes. Default workers=1 because Horilla runs APScheduler IN-PROCESS at
# import — every extra worker spawns a duplicate scheduler that re-fires the cron jobs.
# Only raise GUNICORN_WORKERS if you externalise the scheduler (run it in one process).
gunicorn --bind 0.0.0.0:8000 \
  --workers "${GUNICORN_WORKERS:-1}" --threads "${GUNICORN_THREADS:-8}" \
  --worker-class gthread --timeout 120 \
  horilla.wsgi:application
