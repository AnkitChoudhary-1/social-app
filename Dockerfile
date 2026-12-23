FROM golang:1.27-alpine AS build
ARG VERSION=dev
ARG COMMIT=unknown
WORKDIR /src
COPY backend/go.mod backend/go.sum ./
RUN go mod download
COPY backend ./
RUN CGO_ENABLED=0 GOOS=linux go build -trimpath -ldflags="-s -w -X main.version=${VERSION} -X main.commit=${COMMIT}" -o /out/social-api ./cmd/api

FROM alpine:3.25
LABEL org.opencontainers.image.source="https://github.com/AnkitChoudhary-1/social-app"
LABEL org.opencontainers.image.title="social-app-api"
RUN apk add --no-cache ca-certificates && addgroup -S app && adduser -S -G app app
WORKDIR /app
COPY --from=build /out/social-api /app/social-api
COPY backend/migrations /app/migrations
USER app
ENV LISTEN_ADDR=:8080 MIGRATIONS_DIR=/app/migrations TRUST_PROXY=1
EXPOSE 8080
HEALTHCHECK --interval=30s --timeout=5s --start-period=10s --retries=3 CMD wget -qO- http://127.0.0.1:8080/healthz >/dev/null || exit 1
ENTRYPOINT ["/app/social-api"]
