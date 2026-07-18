# EKS module: control plane + OIDC provider (IRSA) + a small managed node group that hosts
# only core platform add-ons (CoreDNS, ALB controller, ArgoCD, Karpenter controller itself).
# Karpenter then owns all application/workload capacity on top of this baseline — this is the
# standard "baseline nodegroup + Karpenter for everything else" pattern used in production.

resource "aws_iam_role" "cluster" {
  name = "${var.env}-${var.cluster_name}-cluster-role"

  assume_role_policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Effect    = "Allow"
      Principal = { Service = "eks.amazonaws.com" }
      Action    = "sts:AssumeRole"
    }]
  })
}

resource "aws_iam_role_policy_attachment" "cluster_policy" {
  role       = aws_iam_role.cluster.name
  policy_arn = "arn:aws:iam::aws:policy/AmazonEKSClusterPolicy"
}

resource "aws_security_group" "cluster" {
  name_prefix = "${var.env}-${var.cluster_name}-cluster-sg-"
  vpc_id      = var.vpc_id
  tags        = merge(var.tags, { Name = "${var.env}-${var.cluster_name}-cluster-sg" })
}

resource "aws_eks_cluster" "this" {
  name     = var.cluster_name
  role_arn = aws_iam_role.cluster.arn
  version  = var.k8s_version

  vpc_config {
    subnet_ids              = concat(var.private_subnet_ids, var.public_subnet_ids)
    security_group_ids      = [aws_security_group.cluster.id]
    endpoint_private_access = true
    # Public endpoint is env-dependent: open in dev for laptop kubectl access,
    # CIDR-restricted (office/VPN ranges) or fully private in prod behind SSM/bastion.
    endpoint_public_access  = var.endpoint_public_access
    public_access_cidrs     = var.public_access_cidrs
  }

  # Control-plane logs to CloudWatch — audit + authenticator are the two that matter most
  # for a security review / SOC2 style audit trail.
  enabled_cluster_log_types = ["api", "audit", "authenticator", "controllerManager", "scheduler"]

  access_config {
    authentication_mode = "API" # modern EKS access entries instead of aws-auth configmap
  }

  depends_on = [aws_iam_role_policy_attachment.cluster_policy]

  tags = var.tags
}

# --- OIDC provider for IRSA ---
data "tls_certificate" "eks" {
  url = aws_eks_cluster.this.identity[0].oidc[0].issuer
}

resource "aws_iam_openid_connect_provider" "eks" {
  client_id_list  = ["sts.amazonaws.com"]
  thumbprint_list = [data.tls_certificate.eks.certificates[0].sha1_fingerprint]
  url             = aws_eks_cluster.this.identity[0].oidc[0].issuer
  tags            = var.tags
}

# --- Baseline managed node group (system + platform controllers only) ---
resource "aws_iam_role" "node" {
  name = "${var.env}-${var.cluster_name}-node-role"

  assume_role_policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Effect    = "Allow"
      Principal = { Service = "ec2.amazonaws.com" }
      Action    = "sts:AssumeRole"
    }]
  })
}

resource "aws_iam_role_policy_attachment" "node_policies" {
  for_each = toset([
    "arn:aws:iam::aws:policy/AmazonEKSWorkerNodePolicy",
    "arn:aws:iam::aws:policy/AmazonEKS_CNI_Policy",
    "arn:aws:iam::aws:policy/AmazonEC2ContainerRegistryReadOnly",
    "arn:aws:iam::aws:policy/AmazonSSMManagedInstanceCore", # SSM Session Manager node access, no SSH keys
  ])
  role       = aws_iam_role.node.name
  policy_arn = each.value
}

resource "aws_eks_node_group" "baseline" {
  cluster_name    = aws_eks_cluster.this.name
  node_group_name = "baseline-system"
  node_role_arn   = aws_iam_role.node.arn
  subnet_ids      = var.private_subnet_ids

  instance_types = var.baseline_instance_types
  capacity_type  = "ON_DEMAND" # system nodegroup stays on-demand; Karpenter handles spot for workloads

  scaling_config {
    desired_size = var.baseline_desired_size
    min_size     = var.baseline_min_size
    max_size     = var.baseline_max_size
  }

  update_config {
    max_unavailable = 1
  }

  labels = {
    "node-role" = "baseline-system"
  }

  # Taint so only tolerating platform controllers land here — keeps app pods on Karpenter nodes
  taint {
    key    = "node-role"
    value  = "baseline-system"
    effect = "NO_SCHEDULE"
  }

  depends_on = [aws_iam_role_policy_attachment.node_policies]
  tags       = var.tags
}

resource "aws_eks_addon" "this" {
  for_each = var.cluster_addons

  cluster_name                = aws_eks_cluster.this.name
  addon_name                  = each.key
  addon_version               = each.value.version
  resolve_conflicts_on_update = "OVERWRITE"
  depends_on                  = [aws_eks_node_group.baseline]
}

# --- IRSA for Karpenter controller (least-privilege trimmed for brevity — see module README) ---
data "aws_iam_policy_document" "karpenter_assume" {
  statement {
    actions = ["sts:AssumeRoleWithWebIdentity"]
    effect  = "Allow"

    principals {
      type        = "Federated"
      identifiers = [aws_iam_openid_connect_provider.eks.arn]
    }

    condition {
      test     = "StringEquals"
      variable = "${replace(aws_iam_openid_connect_provider.eks.url, "https://", "")}:sub"
      values   = ["system:serviceaccount:karpenter:karpenter"]
    }
  }
}

resource "aws_iam_role" "karpenter" {
  name               = "${var.env}-${var.cluster_name}-karpenter-controller"
  assume_role_policy = data.aws_iam_policy_document.karpenter_assume.json
  tags               = var.tags
}
