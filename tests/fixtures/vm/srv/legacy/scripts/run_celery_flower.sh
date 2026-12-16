#!/usr/bin/env bash
SUAP_PATH=/srv/legacy/suap
CELERY_BROKER_URL=${CELERY_BROKER_URL:-"redis://:SenhaRedisFicticia@192.0.2.10:6379/3"}
FLOWER_BASIC_AUTH=${CELERY_FLOWER_AUTH:-"operador:SenhaFlowerFicticia"}
echo "### Iniciando Celery Flower"
source /srv/legacy/env/bin/activate
cd $SUAP_PATH
celery -b "${CELERY_BROKER_URL}" flower --purge_offline_workers=1 --basic_auth=$FLOWER_BASIC_AUTH
