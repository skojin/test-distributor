FROM crystallang/crystal:1.14-alpine AS builder

WORKDIR /app

COPY shard.yml shard.lock* ./
RUN shards install --production

COPY src/ src/
RUN crystal build src/kamal_distributor.cr -o bin/server --release --static

FROM alpine:3.19

RUN apk add --no-cache sqlite-libs

WORKDIR /app
COPY --from=builder /app/bin/server /app/server

RUN mkdir -p /app/data

ENV PORT=3000
ENV DATABASE_PATH=/app/data/distributor.db

EXPOSE 3000

CMD ["/app/server"]
