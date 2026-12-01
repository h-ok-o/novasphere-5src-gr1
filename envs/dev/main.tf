# AMI Amazon Linux 2023 standard (la variante "minimal" n'a pas l'agent SSM).
# TEST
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
  source = "git::https://github.com/h-ok-o/terraform-aws-ec2.git?ref=4a9e1ec3342d2ca7b8b709044f66d216e7c5d8e0" # v3.0.0

  environment             = var.environment
  vpc_id                  = module.vpc.vpc_id
  subnet_ids              = module.vpc.public_subnets
  ami_id                  = data.aws_ami.al2023.id
  root_device_name        = data.aws_ami.al2023.root_device_name
  instance_type           = var.instance_type
  instance_profile_name   = var.instance_profile_name
  certificate_body        = tls_self_signed_cert.alb.cert_pem
  certificate_private_key = ephemeral.tls_private_key.alb.private_key_pem
  certificate_version     = var.certificate_version
  # Configuration des instances (nginx, secret) : ansible/ via SSM.
}
