#!/bin/bash
exec /srv/app/venv/bin/celery -A suap worker --autoscale=8,3 -l INFO -Q geral,filaexemplo
