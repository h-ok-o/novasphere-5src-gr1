# VPC du registre public : deux zones, sous-réseaux publics, SANS NAT Gateway.
data "aws_availability_zones" "available" {
  state = "available"

  # Zones figées explicitement (CKV_AWS_394) : une nouvelle AZ ne modifie pas le réseau.
  filter {
    name   = "zone-name"
    values = ["${var.aws_region}a", "${var.aws_region}b"]
  }
}

locals {
  azs = slice(data.aws_availability_zones.available.names, 0, 2)
}

module "vpc" {
  source = "git::https://github.com/terraform-aws-modules/terraform-aws-vpc.git?ref=b3abd6df2ecf052451a361ed55b8f06f8742a795" # v6.7.3

  name = "novasphere-${var.environment}"
  cidr = var.vpc_cidr
  azs  = local.azs

  public_subnets          = [for i, _ in local.azs : cidrsubnet(var.vpc_cidr, 8, i)]
  map_public_ip_on_launch = true
  enable_nat_gateway      = false
}
