#!/bin/bash
set -e
NUM_WORKERS=17 # idealmente deve ser 2n + 1 (n = qtd de processadores)
NUM_THREADS=2
source /srv/legacy/env/bin/activate
exec gunicorn suap.wsgi:application -w $NUM_WORKERS --threads $NUM_THREADS -b :8000 --timeout=600
