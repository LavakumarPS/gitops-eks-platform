variable "env" {
  type = string
}

variable "cluster_name" {
  type = string
}

variable "k8s_version" {
  type = string
}

variable "vpc_id" {
  type = string
}

variable "private_subnet_ids" {
  type = list(string)
}

variable "public_subnet_ids" {
  type = list(string)
}

variable "endpoint_public_access" {
  type    = bool
  default = true
}

variable "public_access_cidrs" {
  type    = list(string)
  default = ["0.0.0.0/0"]
}

variable "baseline_instance_types" {
  type    = list(string)
  default = ["m6i.large"]
}

variable "baseline_desired_size" {
  type    = number
  default = 2
}

variable "baseline_min_size" {
  type    = number
  default = 2
}

variable "baseline_max_size" {
  type    = number
  default = 4
}

variable "cluster_addons" {
  description = "map of addon_name => { version = string }"
  type = map(object({
    version = string
  }))
  default = {}
}

variable "tags" {
  type    = map(string)
  default = {}
}
