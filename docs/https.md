🚀 Next Steps

1. Create .env file (copy from .env.example and adjust if needed):
cp .env.example .env
2. Initial certificate generation:
docker compose up certbot
This will request a certificate from Let's Encrypt for dash.edgar-treischl.de.
3. Start services:
docker compose up -d
4. Set up auto-renewal (add to your crontab):
0 2 * * * cd /Users/edgar/Development/dash/dash-deploy && ./scripts/renew-certs.sh
This runs renewal checks daily at 2 AM.
5. Verify HTTPS:
curl -I https://dash.edgar-treischl.de