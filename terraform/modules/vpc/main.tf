# VPC module: 3-AZ, public/private/intra subnets, single or per-AZ NAT depending on env cost profile.
# Tags follow the k8s.io/cluster-autoscaler and kubernetes.io/role conventions required by the
# AWS Load Balancer Controller and (if used) Cluster Autoscaler for subnet auto-discovery.

data "aws_availability_zones" "available" {
  state = "available"
}

locals {
  azs             = slice(data.aws_availability_zones.available.names, 0, var.az_count)
  cluster_tag_key = "kubernetes.io/cluster/${var.cluster_name}"
}

resource "aws_vpc" "this" {
  cidr_block           = var.vpc_cidr
  enable_dns_support   = true
  enable_dns_hostnames = true

  tags = merge(var.tags, {
    Name = "${var.env}-${var.cluster_name}-vpc"
  })
}

resource "aws_internet_gateway" "this" {
  vpc_id = aws_vpc.this.id
  tags   = merge(var.tags, { Name = "${var.env}-igw" })
}

# --- Public subnets (ALB/NLB, NAT gateways) ---
resource "aws_subnet" "public" {
  count                   = local.azs_count
  vpc_id                  = aws_vpc.this.id
  cidr_block              = cidrsubnet(var.vpc_cidr, 4, count.index)
  availability_zone       = local.azs[count.index]
  map_public_ip_on_launch = true

  tags = merge(var.tags, {
    Name                              = "${var.env}-public-${local.azs[count.index]}"
    "kubernetes.io/role/elb"          = "1"
    (local.cluster_tag_key)           = "shared"
  })
}

# --- Private subnets (worker nodes / pods) ---
resource "aws_subnet" "private" {
  count             = local.azs_count
  vpc_id            = aws_vpc.this.id
  cidr_block        = cidrsubnet(var.vpc_cidr, 4, count.index + 8)
  availability_zone = local.azs[count.index]

  tags = merge(var.tags, {
    Name                              = "${var.env}-private-${local.azs[count.index]}"
    "kubernetes.io/role/internal-elb" = "1"
    (local.cluster_tag_key)           = "shared"
  })
}

# --- Intra subnets (Aurora, ElastiCache, PrivateLink interface endpoints — no route to IGW/NAT) ---
resource "aws_subnet" "intra" {
  count             = local.azs_count
  vpc_id            = aws_vpc.this.id
  cidr_block        = cidrsubnet(var.vpc_cidr, 4, count.index + 12)
  availability_zone = local.azs[count.index]

  tags = merge(var.tags, { Name = "${var.env}-intra-${local.azs[count.index]}" })
}

locals {
  azs_count = length(local.azs)
}

# --- NAT: single NAT for dev/staging (cost), one-per-AZ for prod (HA) ---
resource "aws_eip" "nat" {
  count  = var.single_nat_gateway ? 1 : local.azs_count
  domain = "vpc"
  tags   = merge(var.tags, { Name = "${var.env}-nat-eip-${count.index}" })
}

resource "aws_nat_gateway" "this" {
  count         = var.single_nat_gateway ? 1 : local.azs_count
  allocation_id = aws_eip.nat[count.index].id
  subnet_id     = aws_subnet.public[count.index].id
  tags          = merge(var.tags, { Name = "${var.env}-nat-${count.index}" })
  depends_on    = [aws_internet_gateway.this]
}

resource "aws_route_table" "public" {
  vpc_id = aws_vpc.this.id
  tags   = merge(var.tags, { Name = "${var.env}-public-rt" })
}

resource "aws_route" "public_igw" {
  route_table_id         = aws_route_table.public.id
  destination_cidr_block = "0.0.0.0/0"
  gateway_id              = aws_internet_gateway.this.id
}

resource "aws_route_table_association" "public" {
  count          = local.azs_count
  subnet_id      = aws_subnet.public[count.index].id
  route_table_id = aws_route_table.public.id
}

resource "aws_route_table" "private" {
  count  = local.azs_count
  vpc_id = aws_vpc.this.id
  tags   = merge(var.tags, { Name = "${var.env}-private-rt-${count.index}" })
}

resource "aws_route" "private_nat" {
  count                  = local.azs_count
  route_table_id         = aws_route_table.private[count.index].id
  destination_cidr_block = "0.0.0.0/0"
  nat_gateway_id         = var.single_nat_gateway ? aws_nat_gateway.this[0].id : aws_nat_gateway.this[count.index].id
}

resource "aws_route_table_association" "private" {
  count          = local.azs_count
  subnet_id      = aws_subnet.private[count.index].id
  route_table_id = aws_route_table.private[count.index].id
}

# S3 Gateway Endpoint (free, cuts NAT data-transfer cost for ECR image layer pulls via S3, Flyway assets, etc.)
resource "aws_vpc_endpoint" "s3" {
  vpc_id            = aws_vpc.this.id
  service_name      = "com.amazonaws.${var.region}.s3"
  vpc_endpoint_type = "Gateway"
  route_table_ids   = concat(aws_route_table.private[*].id, [aws_route_table.public.id])
  tags              = merge(var.tags, { Name = "${var.env}-s3-gw-endpoint" })
}
