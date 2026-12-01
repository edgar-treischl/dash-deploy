FROM node:22-alpine AS config
WORKDIR /config
COPY mfes.json nginx.conf.template generate-config.js ./
RUN node generate-config.js /config/default.conf

FROM nginx:alpine
COPY --from=config /config/default.conf /etc/nginx/conf.d/default.conf

# Create self-signed certs for build-time validation only
RUN mkdir -p /etc/nginx/certs && \
    openssl req -x509 -newkey rsa:2048 -keyout /etc/nginx/certs/privkey.pem \
    -out /etc/nginx/certs/fullchain.pem -days 365 -nodes \
    -subj "/C=DE/ST=State/L=City/O=Org/CN=localhost" && \
    nginx -t

EXPOSE 80 443
CMD ["nginx", "-g", "daemon off;"]
