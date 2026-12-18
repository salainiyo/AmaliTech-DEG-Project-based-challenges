variable "vpc_id" {
  description = "ID of the VPC where the database is deployed."
  type        = string
}

variable "private_subnet_ids" {
  description = "IDs of the private subnets for the RDS subnet group."
  type        = list(string)
}

variable "web_security_group_id" {
  description = "ID of the web security group allowed to reach PostgreSQL."
  type        = string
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
}

variable "instance_class" {
  description = "Instance class for the RDS PostgreSQL instance."
  type        = string
}
