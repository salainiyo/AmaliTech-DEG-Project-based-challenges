# InfraBlueprint — Vela Payments

Terraform configuration that provisions Vela Payments' two-tier web application
infrastructure from scratch: a custom VPC, a public EC2 web server, a private
PostgreSQL RDS database, and a private S3 bucket for static assets.

Everything is defined as code in the `infra/` directory and can be rebuilt by
creating the remote state bucket and running `terraform init && terraform apply`.

---

## Architecture

```
                                Internet
                                   │
                   80/443 from 0.0.0.0/0
                   22 from allowed_ssh_cidr
                                   │
                                   ▼
        ┌──────────────────────────────────────────────────────────┐
        │  VPC  10.0.0.0/16                                        │
        │                                                          │
        │  Internet Gateway                                        │
        │        │                                                 │
        │        ▼                                                 │
        │  Public Route Table  (0.0.0.0/0 → Internet Gateway)      │
        │   ├─ Public subnet 1  (AZ a)                             │
        │   │    └─ EC2 t2.micro, Amazon Linux 2023  [web-sg]      │
        │   └─ Public subnet 2  (AZ b)                             │
        │                    │                                     │
        │                    │  tcp/5432 inbound only from web-sg  │
        │                    ▼                                     │
        │  Private Route Table (local only)                        │
        │   ├─ Private subnet 1 (AZ a)                             │
        │   │    └─ RDS PostgreSQL 15, db.t3.micro  [db-sg]       │
        │   └─ Private subnet 2 (AZ b)                             │
        └──────────────────────────────────────────────────────────┘
                        │
                        │  IAM instance profile
                        │  s3:GetObject + s3:PutObject (bucket-scoped)
                        ▼
        ┌──────────────────────────────────────────────────────────┐
        │  S3 bucket — static assets                               │
        │  Block Public Access (all 4 enabled), versioning on      │
        └──────────────────────────────────────────────────────────┘
```

Security relationships:

- `web-sg` allows HTTP/HTTPS from the internet, SSH only from
  `var.allowed_ssh_cidr`, and all outbound traffic.
- `db-sg` allows PostgreSQL (5432) **only** from `web-sg` (by security group
  reference, not a CIDR). RDS is in private subnets and not publicly accessible.
- The EC2 instance reaches S3 only through its IAM instance profile, which is
  limited to `s3:GetObject` and `s3:PutObject` on the assets bucket.

---

## Setup

### Prerequisites

- [Terraform](https://developer.hashicorp.com/terraform/install) >= 1.5 with the
  AWS provider (~> 5.0).
- AWS CLI configured with credentials that can manage VPC, EC2, RDS, S3, and
  IAM resources. **Never commit credentials** — use environment variables or
  `~/.aws/credentials`.
- An AWS region where the chosen instance types are available (the example uses
  `eu-north-1`).

### 1. Configure AWS credentials

```bash
aws configure
# or export AWS_ACCESS_KEY_ID=... AWS_SECRET_ACCESS_KEY=... AWS_REGION=eu-north-1
```

### 2. Create the remote state bucket (manual)

The Terraform S3 backend must exist **before** `terraform init`. State is stored
separately from the application bucket. Because the `backend "s3"` block cannot
reference variables, the bucket name is written directly in
`infra/main.tf` (`vela-tfstate-613580718689`, the original author's bucket).
Create your own bucket and update that value before initializing:

```bash
REGION=eu-north-1
STATE_BUCKET=<your-globally-unique-state-bucket>

aws s3api create-bucket \
  --bucket "$STATE_BUCKET" \
  --region "$REGION" \
  --create-bucket-configuration LocationConstraint="$REGION"

aws s3api put-bucket-versioning \
  --bucket "$STATE_BUCKET" \
  --versioning-configuration Status=Enabled

aws s3api put-public-access-block \
  --bucket "$STATE_BUCKET" \
  --public-access-block-configuration \
  BlockPublicAcls=true,IgnorePublicAcls=true,BlockPublicPolicy=true,RestrictPublicBuckets=true
```

Then edit `infra/main.tf`:

```hcl
backend "s3" {
  bucket       = "<your-globally-unique-state-bucket>"
  key          = "vela-payments/terraform.tfstate"
  region       = "eu-north-1"
  use_lockfile = true
}
```

> `LocationConstraint` is required for regions other than `us-east-1`.

### 3. Initialize and plan

From the `infra/` directory:

```bash
cd infra
terraform init
terraform validate
terraform plan -var-file="example.tfvars"
```

`example.tfvars` contains placeholders (including a documentation-only CIDR
`203.0.113.5/32` and a dummy password). It is safe to commit. The commands above
complete a full plan without creating any resources.

### 4. Apply and destroy (optional, creates billable resources)

For a real deployment, copy `example.tfvars` to `terraform.tfvars` (ignored by
git), fill in your own SSH CIDR, database password, and globally unique bucket
name, then:

```bash
terraform apply -var-file="terraform.tfvars"
terraform destroy -var-file="terraform.tfvars"
```

`terraform.tfvars` is excluded by `.gitignore`; only `example.tfvars` is
committed.

> **Instance type note:** the assignment specifies `t2.micro`, which is the
> committed default. Some regions (for example `eu-north-1`) do not offer
> `t2.micro`; in that case override `ec2_instance_type = "t3.micro"` in your
> local `terraform.tfvars` for apply/destroy. The plan still validates with the
> default.

---

## Outputs

| Output | Description |
| --- | --- |
| `ec2_public_ip` | Public IP address of the EC2 web instance |
| `rds_endpoint` | Connection endpoint of the RDS PostgreSQL instance |
| `s3_bucket_name` | Name of the static assets S3 bucket |

---

## Variable reference

| Variable | Type | Default | Controls |
| --- | --- | --- | --- |
| `aws_region` | `string` | _(required)_ | AWS region for all resources |
| `vpc_cidr` | `string` | `10.0.0.0/16` | CIDR block of the custom VPC |
| `public_subnet_cidrs` | `list(string)` | `["10.0.1.0/24", "10.0.2.0/24"]` | CIDRs for the two public subnets (one per AZ) |
| `private_subnet_cidrs` | `list(string)` | `["10.0.11.0/24", "10.0.12.0/24"]` | CIDRs for the two private subnets (one per AZ) |
| `allowed_ssh_cidr` | `string` | _(required)_ | Source CIDR allowed to SSH to EC2 on port 22 |
| `ec2_instance_type` | `string` | `t2.micro` | EC2 instance type for the web server |
| `db_username` | `string` (sensitive) | _(required)_ | RDS master username |
| `db_password` | `string` (sensitive) | _(required)_ | RDS master password |
| `db_name` | `string` | `vela` | Initial database name on RDS |
| `db_instance_class` | `string` | `db.t3.micro` | RDS instance class |
| `s3_bucket_name` | `string` | _(required)_ | Globally unique S3 bucket name for static assets |

---

## Design decisions

1. **RDS in private subnets with no internet path.** The database uses the two
   private subnets, `publicly_accessible = false`, and a security group that
   accepts port 5432 only from `web-sg` by security-group reference. Even if the
   public server is compromised, the database is not directly reachable from the
   internet.

2. **IAM instance profile instead of access keys on EC2.** The web instance gets
   an IAM role scoped to only `s3:GetObject` and `s3:PutObject` on the assets
   bucket, avoiding long-lived credentials on the host and limiting blast radius
   if the instance is compromised.

3. **S3 Block Public Access plus versioning.** All four public access blocks are
   enabled so the bucket is never exposed publicly; versioning preserves object
   history and protects against accidental overwrites/deletes.

4. **Remote S3 backend with native locking.** State is stored in S3 (using
   `use_lockfile = true` for locking, so no DynamoDB table is needed), enabling
   safe shared state and recovery if a local machine is lost. The state bucket
   is separate from the application bucket.

5. **Least-privilege networking and variable-driven configuration.** SSH is
   restricted to `allowed_ssh_cidr`, not `0.0.0.0/0`; subnets, CIDRs, region,
   database credentials, and bucket name are variables with descriptions so the
   same code can be reused across environments.

6. **Data sources instead of hardcoded IDs.** Availability Zones come from
   `aws_availability_zones` and the Amazon Linux 2023 AMI from `aws_ami`, keeping
   the code valid as AWS images and AZs change over time.
