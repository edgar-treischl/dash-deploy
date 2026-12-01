FROM node:22-alpine AS config
WORKDIR /config
COPY mfes.json nginx.conf.template generate-config.js ./
RUN node generate-config.js /config/default.conf

FROM nginx:alpine
COPY --from=config /config/default.conf /etc/nginx/conf.d/default.conf

# Create placeholder cert directory (actual certs are mounted at runtime)
RUN mkdir -p /etc/nginx/certs && \
    touch /etc/nginx/certs/fullchain.pem /etc/nginx/certs/privkey.pem && \
    nginx -t || true

EXPOSE 80 443
CMD ["nginx", "-g", "daemon off;"]
