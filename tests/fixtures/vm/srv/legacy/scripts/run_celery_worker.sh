#!/usr/bin/env bash
SUAP_PATH=/srv/legacy/suap
CELERY_QUEUE=${CELERY_QUEUE:-geral,fila_exemplo}
echo "### Iniciando Celery Worker"
source /srv/legacy/env/bin/activate
cd $SUAP_PATH
# celery -A suap worker --events --concurrency=15 -l INFO -Q $CELERY_QUEUE
celery -A suap worker --autoscale=4,2 --max-memory-per-child=1500000 --max-tasks-per-child=100 -l INFO -Q $CELERY_QUEUE
