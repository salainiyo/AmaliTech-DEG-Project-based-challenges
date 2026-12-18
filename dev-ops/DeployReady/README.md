# DeployReady - Kora Analytics API

Containerised Node.js API with a GitHub Actions CI/CD pipeline that tests, builds, pushes to GHCR, deploys to an AWS EC2 instance via AWS Systems Manager (SSM), and verifies each release with a health check and automatic rollback.

## Architecture

```text
Developer push to main
        |
        v
GitHub Actions
  1. npm ci && npm test
  2. docker build -> ghcr.io/salainiyo/amalitech-deg-project-based-challenges:latest
  3. aws ssm send-command (AWS-RunShellScript)
        |
        v
EC2 instance (eu-north-1, t3.micro)
  4. git pull deploy-ready repo
  5. docker compose pull && docker compose up -d
  6. curl http://localhost:80/health
        |-- ok   -> tag kept, previous image removed
        |-- fail -> restore :previous image and fail pipeline
```

## Endpoints

| Method | Route      | Description                              |
| ------ | ---------- | ---------------------------------------- |
| GET    | `/health`  | Returns `{"status":"ok"}`                |
| GET    | `/metrics` | Returns uptime, memory usage, Node version |
| POST   | `/data`    | Echoes a non-empty JSON object           |

## Run locally

From the repository root:

```bash
cd dev-ops/DeployReady
cp .env.example .env
docker compose up --build
curl http://localhost:3000/health
```

The app is also exposed on host port 80 by Compose: `curl http://localhost:80/health`.

Tests:

```bash
cd dev-ops/DeployReady/app
npm ci
npm test
```

## Repository layout

- `dev-ops/DeployReady/app/` - Node.js API and Jest/Supertest tests
- `dev-ops/DeployReady/Dockerfile` - production image, runs as non-root `node` user
- `dev-ops/DeployReady/docker-compose.yml` - service definition, port 80/3000 mappings, healthcheck, log rotation
- `.github/workflows/deploy.yml` (repository root) - test, build, push, SSM deploy, health check, rollback; the workflow targets the `dev-ops/DeployReady` app directory
- `dev-ops/DeployReady/DEPLOYMENT.md` - AWS infrastructure and deployment details
- `dev-ops/DeployReady/OBSERVABILITY.md` - logging, health checks, alerting, and failure playbook

## Live service

Health endpoint: `http://13.62.99.56/health`

## Decisions

- **AWS SSM over SSH for deploys**: no inbound SSH access is required for CI, and no private key is stored in GitHub Actions. SSH port 22 remains open only to the maintainer's IP for troubleshooting.
- **Single image tag with previous-image rollback**: every release pushes `:latest`; the EC2 host tags the running image as `:previous` before pulling, allowing an immediate rollback if the post-deploy health check fails.
- **Port 80 in Compose**: the security group only exposes HTTP (80) publicly, so Compose publishes host port 80 to the app's container port (3000), while also keeping host port 3000 for local use.
- **Least-privilege pipeline IAM user**: the pipeline uses a dedicated IAM user allowed only to send the deployment command to this instance and read its invocation status.
