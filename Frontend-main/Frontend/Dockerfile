# ----------------------------
# Stage 1: Build Angular App
# ----------------------------
FROM node:22-alpine AS build

WORKDIR /app

# Copy package.json & package-lock.json
COPY package*.json ./
RUN npm ci --no-audit --no-fund

# Copy all source files
COPY . .

# Build Angular (browser only)
RUN npx ng run EventPalnner-FrontEnd:build:production --output-path=dist/browser

# ----------------------------
# Stage 2: Serve with Nginx (OpenShift SAFE)
# ----------------------------
FROM nginxinc/nginx-unprivileged:alpine

# Pick up Alpine security fixes released after the base image was built
USER root
RUN apk upgrade --no-cache

# Copy the built browser output
COPY --from=build /app/dist/browser/browser /usr/share/nginx/html

# Copy complete nginx configuration (replaces main config)
COPY nginx.conf /etc/nginx/nginx.conf

# Create writable nginx temp directories for OpenShift
RUN mkdir -p /tmp/nginx/client_temp \
    /tmp/nginx/proxy_temp \
    /tmp/nginx/fastcgi_temp \
    /tmp/nginx/uwsgi_temp \
    /tmp/nginx/scgi_temp \
 && chown -R 101:101 /tmp/nginx

USER 101

# OpenShift-safe port
EXPOSE 8080

CMD ["nginx", "-g", "daemon off;"]
