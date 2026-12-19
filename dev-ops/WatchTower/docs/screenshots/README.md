# Screenshot Capture Instructions

After starting the stack from `dev-ops/WatchTower/app`:

```bash
cp .env.example .env
docker compose up --build -d
```

The main README screenshots are committed in this directory. To recapture them, save the files here:

1. `prometheus-targets.png`
   - Open http://localhost:9090/targets
   - Confirm the three app scrape jobs and `blackbox-health` targets are `UP`.

2. `grafana-dashboard.png`
   - Open http://localhost:3000 and log in with the credentials from `.env`.
   - Open **Dashboards -> WatchTower -> WatchTower Overview**.
   - Capture the full dashboard including request rate, error rate, health status, scrape status, and 24h uptime panels.

3. `prometheus-alerts.png`
   - While one of the alert tests is firing (for example, after stopping `tracking-service` for more than 1 minute), open http://localhost:9090/alerts.
   - Capture the firing alert with its summary and description.

4. Optional: `error-logs.png`
   - Trigger the error with:

     ```bash
     PAYLOAD=$(python3 -c 'print("{\"item\":" + "["*5000 + "1" + "]"*5000 + ",\"quantity\":1}")')
     curl -X POST \
       -H 'Content-Type: application/json' \
       -d "$PAYLOAD" \
       http://localhost:3001/orders
     ```

   - Run:

     ```bash
     docker compose logs --no-log-prefix order-service | grep -iE 'error|exception'
     ```

   - Capture the filtered error output.

The main README references the first three image files. Re-run these steps if the UI or dashboard layout changes.
