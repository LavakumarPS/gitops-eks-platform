provider "aws" {
  region = var.region

  default_tags {
    tags = {
      Environment = "prod"
      ManagedBy   = "terraform"
      Project     = "gitops-eks-platform"
    }
  }
}

# Auth against the cluster we just created, via exec plugin (no static kubeconfig to leak in CI)
provider "kubernetes" {
  host                   = module.eks.cluster_endpoint
  cluster_ca_certificate = base64decode(module.eks.cluster_ca_data)
  exec {
    api_version = "client.authentication.k8s.io/v1beta1"
    command     = "aws"
    args        = ["eks", "get-token", "--cluster-name", module.eks.cluster_name, "--region", var.region]
  }
}

provider "helm" {
  kubernetes {
    host                   = module.eks.cluster_endpoint
    cluster_ca_certificate = base64decode(module.eks.cluster_ca_data)
    exec {
      api_version = "client.authentication.k8s.io/v1beta1"
      command     = "aws"
      args        = ["eks", "get-token", "--cluster-name", module.eks.cluster_name, "--region", var.region]
    }
  }
}

module "vpc" {
  source = "../../modules/vpc"

  env                = "prod"
  region             = var.region
  cluster_name       = var.cluster_name
  vpc_cidr           = "10.30.0.0/16"
  az_count           = 3
  single_nat_gateway = false  # one NAT per AZ — a single NAT is an AZ-level SPOF in prod
}

module "eks" {
  source = "../../modules/eks"

  env                     = "prod"
  cluster_name            = var.cluster_name
  k8s_version             = "1.30"
  vpc_id                  = module.vpc.vpc_id
  private_subnet_ids      = module.vpc.private_subnet_ids
  public_subnet_ids       = module.vpc.public_subnet_ids
  endpoint_public_access  = false  # prod: private endpoint only, access via SSM-tunneled bastion or VPN
  public_access_cidrs     = []

  baseline_instance_types = ["m6i.xlarge"]
  baseline_desired_size   = 3
  baseline_min_size       = 3
  baseline_max_size       = 6

  cluster_addons = {
    "vpc-cni"    = { version = "v1.18.3-eksbuild.1" }
    "coredns"    = { version = "v1.11.3-eksbuild.1" }
    "kube-proxy" = { version = "v1.30.3-eksbuild.5" }
  }
}

module "argocd" {
  source = "../../modules/argocd-bootstrap"

  env              = "prod"
  argocd_domain    = "argocd-prod.internal.acme.com"
  gitops_repo_url  = var.gitops_repo_url

  depends_on = [module.eks]
}

# --- IRSA roles for platform add-ons ArgoCD will deploy ---
module "irsa_external_secrets" {
  source = "../../modules/irsa"

  role_name             = "prod-external-secrets"
  oidc_provider_arn     = module.eks.oidc_provider_arn
  oidc_provider_url     = module.eks.oidc_provider_url
  namespace             = "external-secrets"
  service_account_name  = "external-secrets"
  managed_policy_arns   = [] # scope to a customer-managed least-privilege SecretsManager policy in real use
}

module "irsa_alb_controller" {
  source = "../../modules/irsa"

  role_name             = "prod-alb-controller"
  oidc_provider_arn     = module.eks.oidc_provider_arn
  oidc_provider_url     = module.eks.oidc_provider_url
  namespace             = "kube-system"
  service_account_name  = "aws-load-balancer-controller"
  managed_policy_arns   = [] # attach the published AWSLoadBalancerControllerIAMPolicy JSON here
}
