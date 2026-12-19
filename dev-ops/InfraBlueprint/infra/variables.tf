variable "aws_region" {
  description = "AWS region to deploy all resources into."
  type        = string
}

variable "vpc_cidr" {
  description = "CIDR block for the VPC."
  type        = string
  default     = "10.0.0.0/16"
}

variable "public_subnet_cidrs" {
  description = "CIDR blocks for the two public subnets, one per Availability Zone."
  type        = list(string)
  default     = ["10.0.1.0/24", "10.0.2.0/24"]
}

variable "private_subnet_cidrs" {
  description = "CIDR blocks for the two private subnets, one per Availability Zone."
  type        = list(string)
  default     = ["10.0.11.0/24", "10.0.12.0/24"]
}

variable "allowed_ssh_cidr" {
  description = "Your IP address in CIDR notation allowed to SSH into the EC2 instance (e.g. 203.0.113.5/32)."
  type        = string
}

variable "ec2_instance_type" {
  description = "Instance type for the public web server (t3.micro is Free Tier eligible in eu-north-1)."
  type        = string
  default     = "t3.micro"
}

variable "db_username" {
  description = "Master username for the RDS instance."
  type        = string
  sensitive   = true
}

variable "db_password" {
  description = "Master password for the RDS instance."
  type        = string
  sensitive   = true
}

variable "db_name" {
  description = "Initial database name created on the RDS instance."
  type        = string
  default     = "vela"
}

variable "db_instance_class" {
  description = "Instance class for the RDS PostgreSQL instance."
  type        = string
  default     = "db.t3.micro"
}

variable "s3_bucket_name" {
  description = "Globally unique name for the S3 static assets bucket."
  type        = string
}
