variable "vpc_id" {
  description = "ID of the VPC where the web server is deployed."
  type        = string
}

variable "public_subnet_id" {
  description = "ID of the public subnet for the EC2 instance."
  type        = string
}

variable "allowed_ssh_cidr" {
  description = "CIDR block allowed to SSH into the EC2 instance."
  type        = string
}

variable "instance_type" {
  description = "EC2 instance type for the public web server."
  type        = string
}

variable "s3_bucket_arn" {
  description = "ARN of the static assets bucket the instance may read and write."
  type        = string
}
