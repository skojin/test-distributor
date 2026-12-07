# Test Distributor

[![CI](https://github.com/skojin/test-distributor/actions/workflows/ci.yml/badge.svg)](https://github.com/skojin/test-distributor/actions/workflows/ci.yml)

Open-source, self-hosted alternative to [Knapsack](https://github.com/knapsackpro/knapsack). Splits test files across parallel CI workers by recorded timings, so every worker finishes at about the same time.

- **Always fresh timings**: unlike Knapsack, no report file to regenerate and commit; every CI run reports timings and the next run uses them.
- **Flaky test detection**: re-run a failed CI job (same `run_id`), files whose result changes between attempts are marked flaky. The UI shows a flaky counter per file and links to the last flaky run.
- **Self-hosted**: test file names and timings stay on your infrastructure.
- **Free**: no per-seat or per-build pricing, MIT licensed.
- **Small**: one static binary, one SQLite file per project, no external services.
- **Framework-agnostic**: simple JSON API, a client is a short script.

Distribution is static per run (computed once from timings), there is no dynamic queue mode.

Written in [Crystal](https://crystal-lang.org) with [Kemal](https://kemalcr.com) and SQLite. One static binary, one SQLite file per project.

## How it works

1. Every CI worker sends the full list of test files to `POST /api/slice` with its `slice_index` / `slice_total` and a shared `run_id`.
2. The first worker to arrive builds the distribution for the whole run; the others get their part from the stored result. Reruns of the same `run_id` get the same files.
3. After the run, each worker reports per-file timings to `POST /api/timings`. Timings are smoothed with EWMA (α = 0.3) and used for the next distribution.

Distribution:

- Files with known timings: greedy, slowest file first to the least loaded slice.
- New files (no timing yet): round-robin across slices, least loaded first.

Extras:

- **Web UI** per run: slices overview, files of one slice with a copy-paste rspec command, link to the CI job, all files with timings.
- **Multi-tenancy**: several projects on one server, each with its own API key and SQLite DB.
- **Retention**: old runs and stale timings are cleaned up in the background.
- **Gzip** request bodies: the client can send `Content-Encoding: gzip`, which keeps large file lists fast from CI runners.

## Clients

The server is framework-agnostic: anything that can send a list of files and report timings can use it.

- Ruby / RSpec: [ci-ruby-test-distribution-samples](https://github.com/skojin/ci-ruby-test-distribution-samples) (`rspec-slice` branch) — single-file CLI + RSpec formatter and a GitHub Actions example.

## Quick start

### Docker

```bash
cp docker-compose.sample.yml docker-compose.yml
# edit TD_PROJECTS: name:api_key
docker compose up -d
curl http://localhost:3000/health
```

The production image is a static binary on Alpine; data lives in `/app/data` (mount a volume).

### Fly.io

[`fly.toml`](fly.toml) runs the production image with a 1 GB volume for SQLite and gives you `https://<app>.fly.dev`. The machine stops when idle and starts on the next request.

```bash
fly launch --copy-config --no-deploy        # pick a unique app name
fly volumes create data --size 1 --region iad
fly secrets set TD_PROJECTS=myapp:$(openssl rand -hex 16)
fly deploy --ha=false                       # exactly one machine
```

### From source

Requires Crystal >= 1.0 and SQLite.

```bash
shards install
make build
TD_PROJECTS=myapp:secret123 ./bin/test-distributor
```

## Configuration

| Variable | Default | Description |
|---|---|---|
| `TD_PROJECTS` | — | Comma-separated `name:api_key` pairs. Only listed projects are served. |
| `TD_DATA_DIR` | `./data` | Directory for per-project SQLite files (`<name>.db`). |
| `PORT` | `3000` | HTTP port. |
| `KEMAL_ENV` | `development` | Set `production` in production. |
| `TD_RETENTION_DAYS` | `14` | Delete runs/slices older than N days. `0` = keep forever. |
| `TD_RETENTION_TIMINGS_DAYS` | `365` | Delete file timings not updated for N days. `0` = keep forever. |
| `TD_EDIT_ENABLED` | — | `1` enables the slice edit page (reorder files of a slice). |

## API

All `/api/*` endpoints require `Authorization: Bearer <api_key>`. Request bodies are JSON, optionally gzip-compressed (`Content-Encoding: gzip`).

### `POST /api/slice`

```json
{
  "run_id": "1234567890",
  "slice_index": 1,
  "slice_total": 3,
  "files": ["spec/models/user_spec.rb", "spec/api/orders_spec.rb"],
  "runner_url": "https://github.com/org/repo/actions/runs/1234567890/job/42"
}
```

- `slice_index` is 1-based.
- `run_id` must be the same for all workers of one CI run. On GitHub Actions use `github.run_id` (stable across re-runs); for a fresh distribution on every re-run use `${{ github.run_id }}-${{ github.run_attempt }}`.
- `runner_url` is optional; shown as a link in the UI.

Response:

```json
{
  "files": ["spec/api/orders_spec.rb"],
  "estimated_ms": 84000,
  "slice_url": "http://host:3000/myapp/a1b2c3d4e5f6a7b8/slices/1"
}
```

### `POST /api/timings`

```json
{
  "timings": {"spec/api/orders_spec.rb": 84213},
  "run_id": "1234567890",
  "slice_index": 1,
  "failed_files": []
}
```

`run_id` and `slice_index` are optional but needed for per-run results and flaky detection.

Response: `{"status": "ok", "count": 1}`

### `GET /health`

No auth. Response: `{"status": "ok"}`

## Web UI

Each run gets a random read-only `public_key`; links are returned as `slice_url` and printed by the client. No login, the key in the URL is the access token.

```
/:project/:public_key/slices          all slices of the run
/:project/:public_key/slices/:index   files of one slice, copy button, CI job link
/:project/:public_key/files           files of the run sorted by duration
/:project/:public_key/files/all       all-time files with timings and flaky stats
/:project/:public_key/flaky?file=...  redirect to the last flaky slice of a file
```

## Development

```bash
make            # build + run locally
make test       # run specs
crystal tool format --check src spec   # formatting (checked in CI)
make dev        # rebuild + restart on change (needs entr)

make docker-run   # dev server in Docker
make docker-test  # specs in Docker
```

## License

[MIT](LICENSE)
