#!/bin/bash
NUM_WORKERS=7
exec /srv/app/venv/bin/gunicorn suap.wsgi:application -w $NUM_WORKERS --threads 2 -b :8000
