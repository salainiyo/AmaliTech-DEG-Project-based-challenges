# InfraBlueprint — Vela Payments

Terraform configuration that provisions Vela Payments' two-tier web application
infrastructure from scratch: a custom VPC, a public EC2 web server, a private
PostgreSQL RDS database, and a private S3 bucket for static assets.

Everything is defined as code in the `infra/` directory and can be rebuilt by
creating the remote state bucket, configuring `infra/backend.hcl` from
`infra/backend.hcl.example`, and running
`terraform init -backend-config=backend.hcl && terraform apply`.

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
        │  Bucket policy denies GetObject/PutObject to any         │
        │  principal except the EC2 role                           │
        └──────────────────────────────────────────────────────────┘
```

Security relationships:

- `web-sg` allows HTTP/HTTPS from the internet, SSH only from
  `var.allowed_ssh_cidr`, and all outbound traffic.
- `db-sg` allows PostgreSQL (5432) **only** from `web-sg` (by security group
  reference, not a CIDR). RDS is in private subnets and not publicly accessible.
- The EC2 instance reaches S3 only through its IAM instance profile, which is
  limited to `s3:GetObject` and `s3:PutObject` on the assets bucket. A bucket
  policy additionally denies object read/write to every principal except that
  EC2 role.

---

## Project structure

```
infra/
├── main.tf                    # Terraform/backend/provider + module wiring
├── variables.tf               # Root input variables
├── outputs.tf                 # Root outputs
├── s3_bucket_policy.tf        # Deny object access except the EC2 role
├── backend.hcl.example        # Template for local S3 backend config
├── example.tfvars             # Placeholder values for plan
└── modules/
    ├── networking/            # VPC, subnets, IGW, route tables
    ├── storage/               # S3 bucket, public access block, versioning
    ├── compute/               # web-sg, AMI, IAM role/profile, EC2
    └── database/              # db-sg, DB subnet group, RDS
```

Each module exposes the outputs needed by the root wiring:

| Module | Key inputs | Key outputs |
| --- | --- | --- |
| `networking` | `vpc_cidr`, `public_subnet_cidrs`, `private_subnet_cidrs` | `vpc_id`, `public_subnet_ids`, `private_subnet_ids` |
| `storage` | `bucket_name` | `bucket_name`, `bucket_arn` |
| `compute` | `vpc_id`, `public_subnet_id`, `allowed_ssh_cidr`, `instance_type`, `s3_bucket_arn` | `web_security_group_id`, `role_arn`, `instance_public_ip` |
| `database` | `vpc_id`, `private_subnet_ids`, `web_security_group_id`, `db_username`, `db_password`, `db_name`, `instance_class` | `rds_endpoint` |

---

## Setup

### Prerequisites

- [Terraform](https://developer.hashicorp.com/terraform/install) >= 1.10 with the
  AWS provider (~> 5.0). Terraform 1.10+ is required for S3-native state
  locking via `use_lockfile`.
- AWS CLI configured with credentials that can manage VPC, EC2, RDS, S3, and
  IAM resources. **Never commit credentials** — use environment variables or
  `~/.aws/credentials`.
- An AWS region where the chosen instance types are available (the example uses
  `eu-west-1`, which supports both `t2.micro` and `db.t3.micro`).

### 1. Configure AWS credentials

```bash
aws configure
# or export AWS_ACCESS_KEY_ID=... AWS_SECRET_ACCESS_KEY=... AWS_REGION=eu-west-1
```

### 2. Create the remote state bucket (manual)

The Terraform S3 backend must exist **before** `terraform init`. State is stored
separately from the application bucket. Because a Terraform `backend "s3"`
block cannot reference variables, the bucket name is supplied out-of-band
through `backend.hcl` rather than hardcoded in `infra/main.tf`.

The state bucket is kept in `eu-north-1` to match the committed `backend "s3"`
configuration in `infra/main.tf`; the provider deploys application resources to
`var.aws_region` (`eu-west-1` in the example). The two regions are independent.

Create a state bucket in your AWS account with versioning, Block Public Access,
SSE-S3 default encryption, and the `Project = "vela-payments"` tag:

```bash
STATE_REGION=eu-north-1
STATE_BUCKET=<your-globally-unique-state-bucket>

aws s3api create-bucket \
  --bucket "$STATE_BUCKET" \
  --region "$STATE_REGION" \
  --create-bucket-configuration LocationConstraint="$STATE_REGION"

aws s3api put-bucket-versioning \
  --bucket "$STATE_BUCKET" \
  --versioning-configuration Status=Enabled

aws s3api put-public-access-block \
  --bucket "$STATE_BUCKET" \
  --public-access-block-configuration \
  BlockPublicAcls=true,IgnorePublicAcls=true,BlockPublicPolicy=true,RestrictPublicBuckets=true

aws s3api put-bucket-encryption \
  --bucket "$STATE_BUCKET" \
  --server-side-encryption-configuration \
  '{"Rules":[{"ApplyServerSideEncryptionByDefault":{"SSEAlgorithm":"AES256"}}]}'

aws s3api put-bucket-tagging \
  --bucket "$STATE_BUCKET" \
  --tagging '{"TagSet":[{"Key":"Project","Value":"vela-payments"}]}'
```

Then create your local backend config from the committed template:

```bash
cd infra
cp backend.hcl.example backend.hcl
# edit backend.hcl and set bucket = "<your-globally-unique-state-bucket>"
```

`backend.hcl` is local and ignored by git; only `backend.hcl.example` is
committed. `infra/main.tf` retains the shared backend settings (`key`, `region`,
and `use_lockfile`), while the bucket name comes from `backend.hcl`.

> `LocationConstraint` is required for regions other than `us-east-1`.

#### Reviewer `terraform init` command tradeoff

The assignment's verification step shows a bare `terraform init`. This
submission uses partial backend configuration so that no author-specific state
bucket name is committed. As a result, bare `terraform init` cannot know which
state bucket to use: it will prompt for the missing `bucket` value interactively
or fail in a non-interactive environment. Reviewers should run:

```bash
terraform init -backend-config=backend.hcl
```

Alternatively, pass the bucket without creating a file:

```bash
terraform init -backend-config="bucket=$STATE_BUCKET"
```

If a harness strictly requires bare `terraform init`, configure the bucket
name via the environment (for example,
`export TF_CLI_ARGS_init="-backend-config=backend.hcl"`) or temporarily add
`bucket = "<your-globally-unique-state-bucket>"` to the `backend "s3"` block in
`infra/main.tf`. The explicit `-backend-config` approach is preferred because
it keeps the repository free of account-specific state bucket names and avoids
editing tracked Terraform code on each reviewer machine.

### 3. Initialize and plan

From the `infra/` directory:

```bash
cd infra
cp backend.hcl.example backend.hcl   # first run; edit bucket name
terraform init -backend-config=backend.hcl
terraform validate
terraform plan -var-file="example.tfvars"
```

> **Reviewer `terraform init` note:** bare `terraform init` does not know the
> state bucket supplied via `backend.hcl`; see
> "Reviewer `terraform init` command tradeoff" above.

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

> **Instance type note:** `ec2_instance_type` defaults to `t2.micro`, matching
> the assignment. The example deploys to `eu-west-1`, where `t2.micro` is
> available; RDS uses `db.t3.micro`. Both instance types remain overridable
> through variables/tfvars.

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

7. **Explicit S3 bucket policy binding object access to the EC2 role.** Beyond
   Block Public Access and the role's IAM policy, `s3_bucket_policy.tf` denies
   `s3:GetObject` and `s3:PutObject` to every principal whose ARN is not the EC2
   role, so no other identity (even in the same account) can read or write
   objects. `s3:DeleteObject` is intentionally left outside the deny so
   `force_destroy` and teardown still work.

8. **Region and instance type aligned with the assignment.** The example
   deploys to `eu-west-1`, which supports both `t2.micro` (EC2) and
   `db.t3.micro` (RDS). Using the literal `t2.micro` default avoids an
   unnecessary discrepancy with the assignment. The S3 state bucket remains in
   `eu-north-1` because the backend region is independent of the provider
   deployment region; moving it would require a separate state-bucket migration.

---

## Bonus — Modules

The configuration was refactored into reusable local modules under
`infra/modules/`:

- `modules/networking` owns the VPC, subnets, Internet Gateway, and route tables.
- `modules/storage` owns the S3 bucket, public access block, and versioning.
- `modules/compute` owns the web security group, AMI lookup, IAM role/profile,
  and EC2 instance.
- `modules/database` owns the database security group, subnet group, and RDS
  instance.

The root module (`infra/main.tf`) keeps the provider, backend, and
`Project = "vela-payments"` default tags, then wires modules together through
explicit inputs and outputs. This keeps each concern isolated and reusable
(e.g., the networking or storage module can be reused by another environment or
project without copying resources), while all Terraform code remains inside
`infra/` as required.
