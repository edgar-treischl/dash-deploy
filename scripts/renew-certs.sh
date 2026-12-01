#!/bin/bash
# Certbot renewal script - run via cron job
# Suggested cron: 0 2 * * * /path/to/scripts/renew-certs.sh

set -e

cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.."

DOCKER_COMPOSE_FILE="docker-compose.yml"

echo "[$(date)] Starting certificate renewal check..."

# Run certbot renewal
docker compose -f "$DOCKER_COMPOSE_FILE" run --rm certbot renew \
    --webroot -w /var/www/certbot --non-interactive
docker compose -f "$DOCKER_COMPOSE_FILE" exec -T nginx nginx -s reload

echo "[$(date)] Certificate renewal check completed."
