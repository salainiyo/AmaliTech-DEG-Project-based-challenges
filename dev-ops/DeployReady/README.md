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
  5. docker compose -f docker-compose.yml -f docker-compose.prod.yml pull && docker compose -f docker-compose.yml -f docker-compose.prod.yml up -d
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

Locally Compose publishes only host port 3000. On the EC2 host, `docker-compose.prod.yml` adds host port 80 for the public endpoint.

Tests:

```bash
cd dev-ops/DeployReady/app
npm ci
npm test
```

## Repository layout

- `dev-ops/DeployReady/app/` - Node.js API and Jest/Supertest tests
- `dev-ops/DeployReady/Dockerfile` - production image, runs as non-root `node` user
- `dev-ops/DeployReady/docker-compose.yml` - service definition, host port 3000, healthcheck, log rotation
- `dev-ops/DeployReady/docker-compose.prod.yml` - production override that adds host port 80 on EC2
- `.github/workflows/deploy.yml` (repository root) - test, build, push, SSM deploy, health check, rollback; the workflow targets the `dev-ops/DeployReady` app directory
- `dev-ops/DeployReady/DEPLOYMENT.md` - AWS infrastructure and deployment details
- `dev-ops/DeployReady/OBSERVABILITY.md` - logging, health checks, alerting, and failure playbook

## Live service

Health endpoint: `http://13.62.99.56/health`

## Decisions

- **AWS EC2 as the deployment target**: the challenge requires a VM with Docker, a restrictive firewall, and a public HTTP endpoint. EC2 provides that directly, and SSM + IAM let the pipeline deploy without inbound SSH. ECS/Fargate, GCP, and Azure were viable alternatives, but they added abstraction or setup the challenge did not require.
- **AWS SSM over SSH for deploys**: no inbound SSH access is required for CI, and no private key is stored in GitHub Actions. SSH port 22 remains open only to the maintainer's IP for troubleshooting.
- **Single image tag with previous-image rollback**: every release pushes `:latest`; the EC2 host tags the running image as `:previous` before pulling, allowing an immediate rollback if the post-deploy health check fails.
- **Port 80 via production override**: the base Compose file publishes host port 3000 for local use, while EC2 deployments add `docker-compose.prod.yml` to publish host port 80 for the security group.
- **Least-privilege pipeline IAM user**: the pipeline uses a dedicated IAM user allowed only to send the deployment command to this instance and read its invocation status.
