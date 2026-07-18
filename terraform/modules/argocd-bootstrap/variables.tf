variable "env" {
  type = string
}

variable "argocd_chart_version" {
  type    = string
  default = "7.7.11"
}

variable "argocd_domain" {
  type = string
}

variable "gitops_repo_url" {
  type = string
}

variable "gitops_repo_revision" {
  type    = string
  default = "main"
}
