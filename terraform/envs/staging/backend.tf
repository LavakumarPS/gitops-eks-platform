terraform {
  required_version = ">= 1.9"

  # Separate state file per environment (dev/staging/prod) with locking via S3 native
  # locking (TF >= 1.10) or a DynamoDB lock table on older versions — swap as needed.
  backend "s3" {
    bucket       = "acme-platform-tfstate"
    key          = "eks-gitops/staging/terraform.tfstate"
    region       = "us-east-1"
    encrypt      = true
    use_lockfile = true # S3 native locking
  }

  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = "~> 5.60"
    }
    kubernetes = {
      source  = "hashicorp/kubernetes"
      version = "~> 2.31"
    }
    helm = {
      source  = "hashicorp/helm"
      version = "~> 2.14"
    }
  }
}
