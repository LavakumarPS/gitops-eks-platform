variable "region" {
  type    = string
  default = "us-east-1"
}

variable "cluster_name" {
  type    = string
  default = "platform-staging"
}

variable "gitops_repo_url" {
  type    = string
  default = "https://github.com/acme/gitops-eks-platform.git"
}
