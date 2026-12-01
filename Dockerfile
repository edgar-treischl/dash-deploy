FROM node:22-alpine AS config
WORKDIR /config
COPY nginx/mfes.json nginx/nginx.conf.template nginx/generate-config.js ./
RUN node generate-config.js /config/default.conf

FROM nginx:alpine

COPY --from=config /config/default.conf /etc/nginx/conf.d/default.conf

# Copy Shell to path expected by nginx.conf
COPY deployments/shell/current/ /srv/shell/

# Copy MFEs to paths expected by nginx.conf
COPY deployments/class/current/ /srv/class/
COPY deployments/academy/current/ /srv/academy/
COPY deployments/zhv/current/ /srv/zhv/

# Create self-signed certs for build-time validation only
# Real certs are mounted at runtime from docker-compose volumes
RUN apk add --no-cache openssl && \
    mkdir -p /etc/letsencrypt/live/dash.edgar-treischl.de && \
    openssl req -x509 -newkey rsa:2048 -keyout /etc/letsencrypt/live/dash.edgar-treischl.de/privkey.pem \
    -out /etc/letsencrypt/live/dash.edgar-treischl.de/fullchain.pem -days 365 -nodes \
    -subj "/C=DE/ST=State/L=City/O=Org/CN=localhost" && \
    nginx -t

EXPOSE 80 443

HEALTHCHECK --interval=30s --timeout=3s --start-period=10s --retries=3 \
  CMD wget --no-verbose --tries=1 --spider http://127.0.0.1/healthz || exit 1

CMD ["nginx", "-g", "daemon off;"]
