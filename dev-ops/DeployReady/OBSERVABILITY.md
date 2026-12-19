# Monitoring and Observability

## Logging

- The app writes structured startup/error output to stdout, which Docker captures through the `json-file` logging driver.
- `docker-compose.yml` sets rotation (`max-size: 10m`, `max-file: 3`) to avoid unbounded disk growth on the EC2 host.
- Review logs with (on EC2, include the production override):

```bash
cd ~/deployready/dev-ops/DeployReady
docker compose -f docker-compose.yml -f docker-compose.prod.yml logs -f api
docker compose -f docker-compose.yml -f docker-compose.prod.yml logs --since 1h api
```

- Pipeline output (including deploy script stdout and health check result) is retained in the GitHub Actions run logs.

## Health checks and alerts

1. **Container healthcheck** - Docker Compose probes `GET /health` inside the container every 30 seconds. On EC2, `docker compose -f docker-compose.yml -f docker-compose.prod.yml ps` and `docker inspect` show `healthy` or `unhealthy`.
2. **CI post-deploy health check** - Every push to `main` verifies `http://localhost:80/health` immediately after deploy. If it fails, the previous image is restored and the workflow fails, so a bad release is visible in GitHub Actions.
3. **CloudWatch alarms** - Two alarms publish to SNS topic `deployready-alerts` in `eu-north-1`:
   - `deployready-ec2-status-check`: EC2 `StatusCheckFailed >= 1` for 2 consecutive minutes.
   - `deployready-high-cpu`: EC2 `CPUUtilization > 80%` for 10 minutes.
   - No personal email subscription is attached to the SNS topic for this project; the alarms are still active signals visible in the CloudWatch console. To add notifications later, subscribe and confirm an endpoint:

```bash
aws sns subscribe \
  --region eu-north-1 \
  --topic-arn arn:aws:sns:eu-north-1:613580718689:deployready-alerts \
  --protocol email \
  --notification-endpoint you@example.com
```

## Spotting failures

- **Failed deployment:** GitHub Actions run for the push is red. Open the `Deploy via AWS SSM` step; the failed run prints SSM stdout/stderr and "Health check failed! Rolling back..." if the new image did not become healthy.
- **Crash / restart loop:** `docker compose -f docker-compose.yml -f docker-compose.prod.yml ps` shows the container restarting or unhealthy (`restart: unless-stopped` keeps retrying). `docker compose -f docker-compose.yml -f docker-compose.prod.yml logs --tail=200 api` exposes startup errors; EC2 status-check alarm fires if the host itself is impaired.
- **Rising error rates / degraded service:** Watch `GET /metrics` (`uptime_seconds`, `memory_mb`) for restarts or memory growth, check log volume/errors over time with `docker compose -f docker-compose.yml -f docker-compose.prod.yml logs --since 1h api`, and rely on the high-CPU alarm or an external uptime monitor polling `http://13.62.99.56/health` every minute.
