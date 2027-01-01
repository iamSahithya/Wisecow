locals {
  cluster_name = var.cluster_name

  common_tags = {
    Project     = "Wisecow"
    Environment = "Dev"
    ManagedBy   = "Terraform"
  }
}

# -------------------------
# VPC
# -------------------------

module "vpc" {
  source = "git::https://github.com/terraform-aws-modules/terraform-aws-vpc.git?ref=de96717ffa9ef9315ea14687055c0d53f85db5c6"

  name = "wisecow-vpc"
  cidr = "10.0.0.0/16"

  azs = slice(data.aws_availability_zones.available.names, 0, 2)

  public_subnets = [
    "10.0.1.0/24",
    "10.0.2.0/24"
  ]

  private_subnets = [
    "10.0.11.0/24",
    "10.0.12.0/24"
  ]

  enable_dns_hostnames = true
  enable_dns_support   = true

  enable_nat_gateway = true
  single_nat_gateway = true

  map_public_ip_on_launch = true

  public_subnet_tags = {
    "kubernetes.io/role/elb"            = "1"
    "kubernetes.io/cluster/wisecow-eks" = "shared"
  }

  private_subnet_tags = {
    "kubernetes.io/role/internal-elb"   = "1"
    "kubernetes.io/cluster/wisecow-eks" = "shared"
  }

  tags = local.common_tags
}

# -------------------------
# EKS Cluster
# -------------------------

module "eks" {
  source = "git::https://github.com/terraform-aws-modules/terraform-aws-eks.git?ref=f057d60777dce405957db9afe9a22cac1783a365"

  name               = var.cluster_name
  kubernetes_version = var.cluster_version

  vpc_id     = module.vpc.vpc_id
  subnet_ids = module.vpc.private_subnets

  endpoint_public_access  = true
  endpoint_private_access = true

  #endpoint_public_access_cidrs = var.cluster_endpoint_public_access_cidrs

  authentication_mode = "API"

  enable_cluster_creator_admin_permissions = true

  # GitHub Actions EKS access
  access_entries = {
    github_actions = {
      principal_arn = aws_iam_role.github_actions.arn

      policy_associations = {
        wisecow = {
          policy_arn = "arn:aws:eks::aws:cluster-access-policy/AmazonEKSEditPolicy"

          access_scope = {
            type       = "namespace"
            namespaces = ["wisecow-ns"]
          }
        }
      }
    }
  }

  addons = {
    coredns = {
      most_recent = true
    }

    kube-proxy = {
      most_recent = true
    }

    vpc-cni = {
      before_compute = true
      most_recent    = true
    }

    eks-pod-identity-agent = {
      most_recent = true
    }
  }


  eks_managed_node_groups = {
    wisecow_workers = {
      name           = "wisecow-workers"
      instance_types = ["t3.small"]
      capacity_type  = "ON_DEMAND"

      min_size     = 1
      max_size     = 3
      desired_size = 2

      ami_type  = "AL2023_x86_64_STANDARD"
      disk_size = 30
    }
  }

  enabled_log_types = [
    "api",
    "audit",
    "authenticator",
    "controllerManager",
    "scheduler"
  ]

  tags = local.common_tags

}


# -------------------------
# GitHub OIDC Provider
# -------------------------

resource "aws_iam_openid_connect_provider" "github" {
  url = "https://token.actions.githubusercontent.com"

  client_id_list = [
    "sts.amazonaws.com"
  ]

  tags = {
    Name    = "github-actions-oidc"
    Project = "Wisecow"
  }
}

# -------------------------
# GitHub Actions IAM Role
# -------------------------

data "aws_iam_policy_document" "github_assume_role" {
  statement {
    effect  = "Allow"
    actions = ["sts:AssumeRoleWithWebIdentity"]

    principals {
      type = "Federated"

      identifiers = [
        aws_iam_openid_connect_provider.github.arn
      ]
    }

    condition {
      test     = "StringEquals"
      variable = "token.actions.githubusercontent.com:aud"

      values = ["sts.amazonaws.com"]
    }

    condition {
      test     = "StringEquals"
      variable = "token.actions.githubusercontent.com:sub"

      values = [
        "repo:${var.github_owner}@${var.github_owner_id}/${var.github_repository}@${var.github_repository_id}:ref:refs/heads/main"
      ]
    }
  }
}

resource "aws_iam_role" "github_actions" {
  name               = "wisecow-github-actions-role"
  assume_role_policy = data.aws_iam_policy_document.github_assume_role.json

  tags = local.common_tags
}

# -------------------------
# GitHub Actions AWS Permission
# -------------------------

resource "aws_iam_role_policy" "github_eks_describe" {
  name = "wisecow-eks-describe"
  role = aws_iam_role.github_actions.id

  policy = jsonencode({
    Version = "2012-10-17"

    Statement = [
      {
        Effect = "Allow"

        Action = [
          "eks:DescribeCluster"
        ]

        Resource = module.eks.cluster_arn
      }
    ]
  })
}