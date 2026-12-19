# Deployment

## 1. Cloud provider and service

**Provider:** AWS (region `eu-north-1`)

**Service:** A single EC2 instance (`t3.micro`, Ubuntu) running Docker and Docker Compose.

### Provisioned resources

- Instance ID: `i-00abc02ba6541fd69`
- Public IP: `13.62.99.56`
- Security group: `kora-sg` (`sg-05088db05f33078b5`)
  - Inbound TCP 80 from `0.0.0.0/0` (public HTTP)
  - Inbound TCP 22 from `41.186.137.218/32` only (maintainer troubleshooting; not open to the world)

### Why AWS

AWS was chosen because it provides all of the required primitives in one place: a virtual machine (EC2), a stateful firewall (security groups), an identity system for the pipeline (IAM), a remote command channel (SSM), and monitoring (CloudWatch). It was also the cloud account already available for this project, so I could focus on the delivery pipeline rather than learning a new provider's networking and identity model.

### Why EC2 instead of another AWS service

The challenge explicitly requires a virtual machine with Docker installed. EC2 gives direct control over the VM, Docker Engine, the Compose stack, and the host firewall. Managed alternatives were considered:

- **ECS/Fargate** — removes host management, but the challenge asks for a VM and the extra control plane would hide the Docker/Compose work.
- **Elastic Beanstalk** — abstracts the VM and deployment process, which makes the pipeline less explicit.
- **Lambda** — not a persistent VM or Docker Compose host.

GCP (`e2-micro`) and Azure (`B1s`) would also satisfy the requirement. AWS was selected because the account, IAM/SSM integration, and CloudWatch alarms were already available and familiar.

### Tradeoffs

A single EC2 instance is simple and low-cost, but it is a single point of failure: no autoscaling, no zero-downtime deploy, and no managed load balancer. For this challenge that is an acceptable tradeoff; a production version would use a load balancer, multiple instances or a managed container service, and infrastructure as code.

## 2. Virtual machine setup

1. Launched an Ubuntu EC2 `t3.micro` instance with a public IPv4 address and the `kora-sg` security group.
2. Installed Docker Engine and the Docker Compose plugin, and enabled Docker on boot.
3. Attached an IAM instance profile with the AWS-managed `AmazonSSMManagedInstanceCore` policy so the SSM agent can receive deployment commands.
4. Set the application port to 3000 in `.env` on the host (`PORT=3000`). Locally, Compose publishes host port 3000. On EC2, the deploy workflow also applies `docker-compose.prod.yml`, which publishes host port 80 to the container for the public endpoint.

## 3. Docker and image pull

The GitHub Actions workflow (`.github/workflows/deploy.yml` at the repository root) runs on every push to `main`:

1. Runs `npm ci` and `npm test` in `dev-ops/DeployReady/app/`.
2. Builds the Docker image from `dev-ops/DeployReady/Dockerfile` (context `dev-ops/DeployReady`) and pushes `ghcr.io/salainiyo/amalitech-deg-project-based-challenges:latest` to GitHub Container Registry using the workflow's `GITHUB_TOKEN`. The package is public, so only the Actions job authenticates to push.
3. Sends a shell script to the EC2 instance through AWS SSM `SendCommand` using the dedicated `deployready-pipeline` IAM user, whose only permissions are:
   - `ssm:SendCommand` on instance `i-00abc02ba6541fd69` and document `AWS-RunShellScript`
   - `ssm:GetCommandInvocation` to poll command status
4. On the EC2 host, the script pulls the repository from GitHub, enters `dev-ops/DeployReady`, clears any cached GHCR credentials, pulls the public image anonymously via `docker compose -f docker-compose.yml -f docker-compose.prod.yml pull`, tags the current image as `:previous`, runs `docker compose -f docker-compose.yml -f docker-compose.prod.yml up -d`, then checks `http://localhost:80/health`.
5. If the health check fails, it stops the stack, restores the `:previous` image tag, brings the stack back up with the same Compose files, and fails the workflow.

GitHub repository secrets used: `AWS_ACCESS_KEY_ID` and `AWS_SECRET_ACCESS_KEY` (dedicated pipeline user). No keys, `.env`, or `.pem` files are committed.

## 4. Check if the container is running

On the instance (via SSM Session Manager or SSH from the allowed IP):

```bash
cd ~/deployready/dev-ops/DeployReady
docker compose -f docker-compose.yml -f docker-compose.prod.yml ps
docker inspect --format '{{.State.Health.Status}}' $(docker compose -f docker-compose.yml -f docker-compose.prod.yml ps -q api)
curl -i http://localhost:80/health
```

From outside:

```bash
curl -i http://13.62.99.56/health
# HTTP/1.1 200 OK
# {"status":"ok"}
```

## 5. View application logs

```bash
cd ~/deployready/dev-ops/DeployReady
docker compose -f docker-compose.yml -f docker-compose.prod.yml logs -f api          # follow logs
docker compose -f docker-compose.yml -f docker-compose.prod.yml logs --tail=200 api  # recent logs
```

Compose configures the `json-file` driver with `max-size: 10m` and `max-file: 3`, so logs are rotated automatically. See `OBSERVABILITY.md` for monitoring and failure playbook details.

## Notes

- The pipeline uses `:latest` plus a local `:previous` image tag for rollback.
- The EC2 public IP is not an Elastic IP; stopping and starting the instance may change it. Allocate an Elastic IP if a stable address is needed.
