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

The challenge explicitly requires a virtual machine with Docker installed. EC2 gives direct control over the VM, Docker Engine, the Compose stack, and the host firewall.

### Tradeoffs

A single EC2 instance is simple and low-cost, but it is a single point of failure: no autoscaling, no zero-downtime deploy, and no managed load balancer.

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

## 6. Bonus: automated rollback

**Chosen bonus:** Implement a rollback step in the pipeline that re-deploys the previous image if the health check fails after deploy.

### What was added

The EC2 deploy script keeps a local `:previous` image tag so a failed release can be reverted without rebuilding:

1. Before pulling the new image, tag the currently running image as `:previous`.
2. Pull the new `:latest` image and start the stack with `docker compose up -d`.
3. Check the new release with `curl -f http://localhost:80/health`.
4. If the health check fails:
   - stop the stack,
   - remove the bad `:latest` image,
   - retag `:previous` as `:latest`,
   - start the stack again,
   - exit non-zero so the SSM command and GitHub Actions workflow fail.
5. If the health check succeeds, remove the `:previous` tag.

### Why this bonus

This directly addresses Kora Analytics’ original problem: a manual release could break the service and nobody would know until a customer complained. With the rollback step, a release that fails its health check is automatically reverted to the last working image, and the failed deployment is visible as a red GitHub Actions run.

It also fits the single-host Docker Compose architecture without adding a new control plane, load balancer, or infrastructure tool.

### Why not the other bonus options

- **Terraform:** The challenge allows console provisioning, and infrastructure-as-code is covered separately in the `InfraBlueprint` challenge. Adding Terraform here would expand the scope beyond the deployment pipeline.
- **CloudWatch `/health` alarm:** The project has CloudWatch EC2 status and CPU alarms, but they do not probe `/health` directly. They are supporting observability, not the bonus being claimed.

### Limitations

- The rollback is tag-based, not an immutable image digest.
- The first deployment has no `:previous` image to restore.
- Only health-check failures trigger rollback; a failure during `docker compose pull` or `up` exits earlier.
- There is no workflow concurrency lock, so overlapping deployments could race.

### Where to verify

The rollback logic is in `.github/workflows/deploy.yml`, in the `Deploy via AWS SSM` step.

## Notes

- The pipeline uses `:latest` plus a local `:previous` image tag for rollback.
- The EC2 public IP is not an Elastic IP; stopping and starting the instance may change it. Allocate an Elastic IP if a stable address is needed.
