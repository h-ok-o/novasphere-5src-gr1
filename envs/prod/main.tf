# AMI Amazon Linux 2023 standard (la variante "minimal" n'a pas l'agent SSM).
data "aws_ami" "al2023" {
  most_recent = true
  owners      = ["amazon"]

  filter {
    name   = "name"
    values = ["al2023-ami-2023.*-x86_64"]
  }

  filter {
    name   = "architecture"
    values = ["x86_64"]
  }
}

locals {
  # Un secret par environnement : /novasphere/dev/... ou /novasphere/prod/...
  # Le secret est stocké dans Parameter Store par secrets.tf.
  secret_path = "/novasphere/${var.environment}/db_password"
}

module "web" {
  source = "git::https://github.com/h-ok-o/terraform-aws-ec2.git?ref=2a8fff3f571de175581b0f979245b33d8e2c1cf3" # v3.0.0

  environment           = var.environment
  vpc_id                = module.vpc.vpc_id
  subnet_ids            = module.vpc.public_subnets
  ami_id                = data.aws_ami.al2023.id
  root_device_name      = data.aws_ami.al2023.root_device_name
  instance_type         = var.instance_type
  instance_profile_name = var.instance_profile_name
  certificate_arn       = aws_acm_certificate.alb.arn
  # Configuration des instances (nginx, secret) : ansible/ via SSM.
}
