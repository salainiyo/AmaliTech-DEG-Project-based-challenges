terraform {
  required_version = ">= 1.10"

  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = "~> 5.0"
    }
  }

  backend "s3" {
    bucket       = "vela-tfstate-613580718689"
    key          = "vela-payments/terraform.tfstate"
    region       = "eu-north-1"
    use_lockfile = true
  }
}

provider "aws" {
  region = var.aws_region

  default_tags {
    tags = {
      Project = "vela-payments"
    }
  }
}

module "networking" {
  source = "./modules/networking"

  vpc_cidr             = var.vpc_cidr
  public_subnet_cidrs  = var.public_subnet_cidrs
  private_subnet_cidrs = var.private_subnet_cidrs
}

module "storage" {
  source = "./modules/storage"

  bucket_name = var.s3_bucket_name
}

module "compute" {
  source = "./modules/compute"

  vpc_id           = module.networking.vpc_id
  public_subnet_id = module.networking.public_subnet_ids[0]
  allowed_ssh_cidr = var.allowed_ssh_cidr
  instance_type    = var.ec2_instance_type
  s3_bucket_arn    = module.storage.bucket_arn
}

module "database" {
  source = "./modules/database"

  vpc_id                = module.networking.vpc_id
  private_subnet_ids    = module.networking.private_subnet_ids
  web_security_group_id = module.compute.web_security_group_id
  db_username           = var.db_username
  db_password           = var.db_password
  db_name               = var.db_name
  instance_class        = var.db_instance_class
}
