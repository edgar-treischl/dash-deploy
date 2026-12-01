FROM node:22-alpine AS config
WORKDIR /config
COPY mfes.json nginx.conf.template generate-config.js ./
RUN node generate-config.js /config/default.conf

FROM nginx:alpine
COPY --from=config /config/default.conf /etc/nginx/conf.d/default.conf

# Create self-signed certs for build-time validation only
RUN apk add --no-cache openssl && \
    mkdir -p /etc/letsencrypt/live/dash.edgar-treischl.de && \
    openssl req -x509 -newkey rsa:2048 -keyout /etc/letsencrypt/live/dash.edgar-treischl.de/privkey.pem \
    -out /etc/letsencrypt/live/dash.edgar-treischl.de/fullchain.pem -days 365 -nodes \
    -subj "/C=DE/ST=State/L=City/O=Org/CN=localhost" && \
    nginx -t

EXPOSE 80 443
CMD ["nginx", "-g", "daemon off;"]
