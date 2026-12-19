# syntax=docker/dockerfile:1
# Build from the repo root, because the server reads contract/seed:
#   docker build -f web/Dockerfile .
#   fly deploy . --config web/fly.toml --dockerfile web/Dockerfile

FROM golang:1.27-alpine AS build
WORKDIR /src/web
COPY web/go.mod web/go.sum ./
RUN go mod download
COPY web/cmd ./cmd
COPY web/internal ./internal
RUN CGO_ENABLED=0 go build -trimpath -ldflags="-s -w" -o /siren ./cmd/siren

# ca-certificates for Apple's keys and R2 over TLS; sqlite for looking at the
# database with `fly ssh console`.
FROM alpine:3.24
RUN apk add --no-cache ca-certificates sqlite
WORKDIR /app
COPY --from=build /siren ./siren
COPY contract/seed ./contract/seed
ENV CONTRACT_DIR=/app/contract DATABASE_PATH=/data/siren.db PORT=8080
EXPOSE 8080
CMD ["/app/siren"]
