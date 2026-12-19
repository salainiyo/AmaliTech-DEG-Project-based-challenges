# WatchTower - Observability Stack for Reyla Logistics

WatchTower adds metrics collection, dashboards, alerting, and queryable logs to Reyla Logistics' three backend services:

- `order-service` (port `3001`)
- `tracking-service` (port `3002`)
- `notification-service` (port `3003`)

All required components run together with Docker Compose from the `app/` directory.

## Architecture

```mermaid
flowchart LR
    Client[Client traffic] --> Order[order-service :3001]
    Client --> Tracking[tracking-service :3002]
    Client --> Notification[notification-service :3003]

    subgraph Core[Core services]
        Order
        Tracking
        Notification
    end

    Prometheus[Prometheus :9090] -->|scrape /metrics every 15s| Order
    Prometheus -->|scrape /metrics every 15s| Tracking
    Prometheus -->|scrape /metrics every 15s| Notification

    Blackbox[blackbox-exporter :9115] -->|probe /health| Order
    Blackbox -->|probe /health| Tracking
    Blackbox -->|probe /health| Notification

    Prometheus -->|scrape /probe| Blackbox
    Prometheus -->|evaluate rules| Alerts[prometheus/alerts.yml]
    Grafana[Grafana :3000] -->|PromQL| Prometheus

    Operator[Operator] --> Grafana
    Operator --> Prometheus
```

## Repository Layout

```text
dev-ops/WatchTower/
├── README.md
├── docs/screenshots/README.md
└── app/
    ├── .env.example
    ├── docker-compose.yml
    ├── order-service/
    ├── tracking-service/
    ├── notification-service/
    ├── prometheus/
    │   ├── entrypoint.sh
    │   ├── prometheus.yml
    │   ├── alerts.yml
    │   ├── blackbox.yml
    │   └── tests.yml
    └── grafana/
        ├── entrypoint.sh
        ├── provisioning/
        │   ├── datasources/prometheus.yml.tmpl
        │   └── dashboards/dashboards.yml
        └── dashboards/watchtower.json
```

## Setup

Prerequisites: Docker and Docker Compose v2.

```bash
cd dev-ops/WatchTower/app
cp .env.example .env
docker compose up --build -d
docker compose ps
```

Services are exposed on the host using the ports in `.env`:

| Component | URL |
| --- | --- |
| order-service | http://localhost:3001 |
| tracking-service | http://localhost:3002 |
| notification-service | http://localhost:3003 |
| Prometheus | http://localhost:9090 |
| Grafana | http://localhost:3000 |
| blackbox-exporter | http://localhost:9115 |

Grafana uses `GRAFANA_ADMIN_USER` and `GRAFANA_ADMIN_PASSWORD` from `.env` (defaults in `.env.example` are `admin` / `change-me`).

Service names and ports for all components come from `.env`. At container startup, `prometheus/entrypoint.sh` renders the `prometheus.yml` env template to `/tmp/prometheus.yml` with the service and blackbox names/ports, and `grafana/entrypoint.sh` renders the Prometheus datasource URL from `PROMETHEUS_NAME` and `PROMETHEUS_PORT`. After changing values in `.env`, recreate the containers so the rendered configs are regenerated:

```bash
docker compose up -d --force-recreate
```

### Verify the stack

The commands below use the default ports from `.env.example`; substitute your `.env` values if you changed them.

```bash
curl -s http://localhost:3001/health
curl -s http://localhost:3002/health
curl -s http://localhost:3003/health
```

Prometheus targets:

```bash
curl -s http://localhost:9090/api/v1/targets | jq \
  '.data.activeTargets[] | {job: .labels.job, service: .labels.service, health}'
```

Expected: the three app scrape jobs and all blackbox health targets report `"health": "up"`.

Alert rules loaded:

```bash
curl -s http://localhost:9090/api/v1/rules | jq \
  '.data.groups[].rules[] | {name, state, health}'
```

Expected: `ServiceDown`, `HighErrorRate`, and `ServiceNotScraping` are loaded and healthy.

Grafana dashboard provisioned automatically:

```bash
curl -s -u admin:change-me \
  'http://localhost:3000/api/search?query=WatchTower' | jq
```

Open http://localhost:3000 and select the **WatchTower Overview** dashboard under the **WatchTower** folder. No manual import is required.

Stop the stack with:

```bash
docker compose down
```

## Dashboard Walkthrough

Screenshots below were captured from a live local run of the stack. See `docs/screenshots/README.md` for recapture instructions.

### Prometheus Targets

![Prometheus targets](docs/screenshots/prometheus-targets.png)

Shows every configured scrape target. The three service jobs should be `UP`, and the blackbox `blackbox-health` job should show all three `/health` probes `UP`.

### Grafana Dashboard

![Grafana dashboard](docs/screenshots/grafana-dashboard.png)

The provisioned **WatchTower Overview** dashboard contains:

- **HTTP Request Rate by Service** - request rate per service over a 5-minute window, excluding `/metrics` and `/health` traffic.
- **5xx Error Rate by Service** - percentage of requests returning 5xx responses over a 5-minute window.
- **Current Health Status** - blackbox `/health` probe result per service, mapped to `UP` (green) or `DOWN` (red).
- **Prometheus Scrape Status** - `up` metric per service, showing whether Prometheus can scrape `/metrics`.
- **24h Uptime** (bonus) - percentage of successful blackbox health probes over the past 24 hours.

### Prometheus Alerts

![Prometheus alerts](docs/screenshots/prometheus-alerts.png)

Shows firing and pending alert rules from `prometheus/alerts.yml`.

## Alert Testing

Alert rules live in `app/prometheus/alerts.yml` and are loaded by the `app/prometheus/prometheus.yml` config rendered to `/tmp/prometheus.yml` at container startup.

### Automated rule tests

```bash
cd dev-ops/WatchTower/app
docker compose up -d prometheus
docker compose exec prometheus \
  sh -c 'cd /etc/prometheus && promtool test rules tests.yml'
```

`tests.yml` covers all three rules, including a synthetic `HighErrorRate` case with 5xx and 200 request counters. This isolates each rule without needing live production-style traffic.

Also validate rule syntax:

```bash
docker compose exec prometheus \
  promtool check rules /etc/prometheus/alerts.yml
```

### `ServiceDown`

1. Stop one service:

   ```bash
   docker compose stop tracking-service
   ```

2. Wait more than 1 minute.

3. Check the firing alerts:

   ```bash
   curl -s http://localhost:9090/api/v1/alerts | jq \
     '.data.alerts[] | {alert: .labels.alertname, state, service: .labels.service}'
   ```

4. Confirm `ServiceDown` is `firing` for `tracking-service` with severity `critical`.

5. Restore the service:

   ```bash
   docker compose start tracking-service
   ```

6. Confirm the alert returns to inactive after the next evaluations and healthy probes.

### `ServiceNotScraping`

1. Stop one service:

   ```bash
   docker compose stop notification-service
   ```

2. Wait more than 2 minutes.

3. Query `/api/v1/alerts` as above and confirm `ServiceNotScraping` is `firing` for `notification-service` with severity `warning`.

4. Restore the service:

   ```bash
   docker compose start notification-service
   ```

Because a stopped container fails both its scrape and its health probe, `ServiceDown` and `ServiceNotScraping` can overlap during a full outage. `ServiceDown` is evaluated from the blackbox health probe (`probe_success`) and fires after 1 minute; `ServiceNotScraping` is evaluated from Prometheus scrape health (`up`) and fires after 2 minutes. The `promtool` tests isolate both conditions.

### `HighErrorRate`

The provided services do not have a route that intentionally returns 5xx. To generate real 500 responses without changing service code, send `order-service` a deeply nested JSON value that exceeds the JavaScript call stack limit during response serialization:

```bash
PAYLOAD=$(python3 -c 'print("{\"item\":" + "["*5000 + "1" + "]"*5000 + ",\"quantity\":1}")')
for i in $(seq 1 60); do
  curl -s -o /dev/null -X POST \
    -H 'Content-Type: application/json' \
    -d "$PAYLOAD" \
    http://localhost:3001/orders
  sleep 2
done
```

Wait for the 5-minute rate window and the 1-minute `for` duration to pass, then check:

```bash
curl -s http://localhost:9090/api/v1/alerts | jq \
  '.data.alerts[] | {alert: .labels.alertname, state, service: .labels.service}'
```

Confirm `HighErrorRate` is `firing` for `order-service` with severity `warning`. Stop sending errors and confirm the alert resolves after the 5-minute window clears.

### Validation results

During a full local run of the stack:

- Stopping `tracking-service` produced `ServiceDown` (`critical`) after about 1 minute and `ServiceNotScraping` (`warning`) after about 2 minutes.
- Starting `tracking-service` cleared both of those alerts.
- Sending the nested JSON payload loop to `order-service` produced `HighErrorRate` (`warning`) for `order-service`.
- `promtool check rules` and `promtool test rules` both passed for all three alert rules.

## Logging

All services use Docker Compose's `json-file` log driver with rotation (`max-size: 10m`, `max-file: 3`). Service startup and notification events are already emitted as JSON lines.

### Live logs from all services

```bash
cd dev-ops/WatchTower/app
docker compose logs -f
```

Example output:

```text
order-service        | {"level":"info","service":"order-service","msg":"Listening on port 3001"}
tracking-service     | {"level":"info","service":"tracking-service","msg":"Listening on port 3002"}
notification-service | {"level":"info","service":"notification-service","msg":"Listening on port 3003"}
```

### Errors from a specific service

```bash
cd dev-ops/WatchTower/app
docker compose logs -f --no-log-prefix order-service | grep -iE 'error|exception'
```

To generate an error, send `order-service` a deeply nested JSON value:

```bash
PAYLOAD=$(python3 -c 'print("{\"item\":" + "["*5000 + "1" + "]"*5000 + ",\"quantity\":1}")')
curl -X POST \
  -H 'Content-Type: application/json' \
  -d "$PAYLOAD" \
  http://localhost:3001/orders
```

Example filtered output:

```text
RangeError: Maximum call stack size exceeded
    at JSON.stringify (<anonymous>)
    at stringify (/app/node_modules/express/lib/response.js:1170:19)
```

For structured JSON error events emitted by a service, use `jq` instead:

```bash
docker compose logs -f --no-log-prefix order-service \
  | jq -c 'select(.level == "error")'
```

## Bonus: 24h Uptime Graph

The **24h Uptime** panel uses:

```promql
avg_over_time(probe_success{job="blackbox-health"}[24h]) * 100
```

It shows the percentage of successful blackbox health probes for each service over the past 24 hours. It was added because it reuses the existing blackbox health signal and gives Reyla a quick view of whether services have been continuously healthy, without extra infrastructure.

## Design Decisions

- **Blackbox exporter for health**: `/metrics` is a Prometheus exposition endpoint, while `/health` returns JSON. Probing `/health` with blackbox-exporter directly measures the endpoint required by the `ServiceDown` alert and separates health failures from scrape failures.
- **Separate `probe_success` and `up` signals**: `ServiceDown` uses `probe_success`; `ServiceNotScraping` uses `up`. This makes the two alerts meaningful even when their conditions overlap during a full outage.
- **Consistent `service` label**: Every scrape target carries a `service` label so PromQL, dashboard legends, and alert annotations group cleanly by service.
- **Grafana provisioning**: The datasource provisioning file is rendered from its template at startup, and the dashboard JSON and provider config are mounted read-only, so the dashboard loads automatically with no manual import.
- **Environment-driven configuration**: Host and internal ports, container/host names, credentials, Docker network aliases, Prometheus scrape targets, blackbox health targets, and the Grafana datasource all come from `.env`. Because Docker Compose cannot interpolate service names used as YAML keys, the Compose service keys remain fixed identifiers (`order-service`, etc.); runtime names use env-driven aliases and rendered configs instead. Prometheus and Grafana configs are rendered at container startup, so `docker compose up -d --force-recreate` applies changes to `.env`.
- **JSON log driver**: Every service uses `json-file` with log rotation to avoid unbounded disk growth while preserving Docker's JSON log envelope.

## Pre-Submission Checklist

- [x] `docker compose up --build` starts all services, Prometheus, blackbox-exporter, and Grafana without errors.
- [x] `.env.example` is committed; `.env` is not committed.
- [x] Prometheus `/targets` shows all three service scrape targets and health probes as `UP`.
- [x] Grafana dashboard loads automatically without manual import.
- [x] All three alert rules are present in `app/prometheus/alerts.yml`.
- [x] Each rule has `summary` and `description` annotations.
- [x] README documents how each alert was tested.
- [x] Both log commands are documented with example output.
- [x] Screenshots are added under `docs/screenshots/` following `docs/screenshots/README.md`.
- [x] Commit history shows progress over time.
- [x] GitHub repository is public.
