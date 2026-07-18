variable "env" {
  type = string
}

variable "region" {
  type = string
}

variable "cluster_name" {
  type = string
}

variable "vpc_cidr" {
  type = string
}

variable "az_count" {
  type    = number
  default = 3
}

variable "single_nat_gateway" {
  description = "true = 1 NAT for whole VPC (dev/staging cost savings), false = 1 NAT per AZ (prod HA)"
  type        = bool
  default     = true
}

variable "tags" {
  type    = map(string)
  default = {}
}
