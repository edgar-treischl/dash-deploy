#!/bin/bash
# Certbot renewal script - run via cron job
# Suggested cron: 0 2 * * * /path/to/scripts/renew-certs.sh

set -e

CERTS_DIR="./certs"
DOCKER_COMPOSE_FILE="docker-compose.yml"

echo "[$(date)] Starting certificate renewal check..."

# Run certbot renewal
docker compose -f "$DOCKER_COMPOSE_FILE" run --rm certbot renew --non-interactive

echo "[$(date)] Certificate renewal check completed."
