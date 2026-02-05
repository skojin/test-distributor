# ---- base ----
FROM crystallang/crystal:1.22-alpine AS base

RUN apk add --no-cache sqlite-dev sqlite-static

WORKDIR /app

COPY shard.yml shard.lock* ./

# ---- test (make docker-test) ----
FROM base AS test

RUN shards install
COPY src/ src/
COPY spec/ spec/
ENV KEMAL_ENV=test
ENV TD_PROJECTS=testapp:testkey
ENV TD_DATA_DIR=/tmp/test-distributor
CMD ["crystal", "spec"]

# ---- dev (make docker-run) ----
FROM base AS dev

RUN shards install --production
COPY src/ src/
RUN mkdir -p bin data
RUN crystal build src/tests_distributor.cr -o bin/test-distributor

ENV PORT=3000
ENV TD_DATA_DIR=/app/data

EXPOSE 3000

CMD ["/app/bin/test-distributor"]

# ---- builder ----
FROM base AS builder

RUN shards install --production
COPY src/ src/
RUN crystal build src/tests_distributor.cr -o test-distributor --release --static --no-debug

# ---- production ----
FROM alpine:3.25

WORKDIR /app
COPY --from=builder /app/test-distributor /app/test-distributor

RUN mkdir -p /app/data

ENV PORT=3000
ENV TD_DATA_DIR=/app/data
ENV KEMAL_ENV=production

EXPOSE 3000

CMD ["/app/test-distributor"]
