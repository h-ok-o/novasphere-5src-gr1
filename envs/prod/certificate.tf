# Certificat TLS de l'ALB : clé privée + certificat auto-signé, importés dans ACM.
#
# La clé privée est éphémère : générée à chaque run, transmise uniquement à des
# attributs en écriture seule (*_wo). Elle n'est jamais dans le plan ni dans le
# state, comme db_password (voir SECURITE.md). Terraform ne la mémorise pas :
# certificate_version est le seul signal de rotation.
#
# Pas de nom de domaine dans le Learner Lab : le certificat couvre le nom DNS de
# l'ALB (<nom>-<id>.<région>.elb.amazonaws.com) via un joker sur un seul label.
# Auto-signé : les navigateurs l'affichent comme non fiable.

locals {
  certificate_dns_name = "*.${var.aws_region}.elb.amazonaws.com"
}

ephemeral "tls_private_key" "alb" {
  algorithm = "RSA"
  rsa_bits  = 2048
}

resource "tls_self_signed_cert" "alb" {
  private_key_pem_wo         = ephemeral.tls_private_key.alb.private_key_pem
  private_key_pem_wo_version = var.certificate_version

  subject {
    common_name  = local.certificate_dns_name
    organization = "NovaSphere"
  }

  dns_names = [local.certificate_dns_name]

  validity_period_hours = var.certificate_validity_hours
  early_renewal_hours   = 720 # renouvelé par un apply lancé moins de 30 jours avant l'expiration

  allowed_uses = [
    "key_encipherment",
    "digital_signature",
    "server_auth",
  ]
}

resource "aws_acm_certificate" "alb" {
  certificate_body       = tls_self_signed_cert.alb.cert_pem
  private_key_wo         = ephemeral.tls_private_key.alb.private_key_pem
  private_key_wo_version = var.certificate_version

  tags = {
    Name = "novasphere-${var.environment}-alb"
  }

  lifecycle {
    # Tout nouveau certificat (rotation ou renouvellement) donne un nouvel import
    # ACM, signé dans le même apply avec la même clé éphémère. Le nouveau
    # certificat est attaché au listener avant la suppression de l'ancien.
    create_before_destroy = true
    replace_triggered_by  = [tls_self_signed_cert.alb.id]
  }
}
