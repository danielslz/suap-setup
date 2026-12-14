#!/bin/bash
exec /srv/app/venv/bin/celery -A suap flower -b redis://:SenhaFicticia123@10.0.0.5:6379/3 --basic_auth=admin:SenhaFlower456
