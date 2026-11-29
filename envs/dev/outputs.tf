output "alb_dns_name" {
  description = "Nom DNS de l'ALB."
  value       = module.web.alb_dns_name
}

output "app_url" {
  description = "URL HTTPS de l'application (http:// redirige ici en 301)."
  value       = "https://${module.web.alb_dns_name}/"
}

output "certificate_arn" {
  description = "ARN du certificat ACM importé sur le listener HTTPS."
  value       = aws_acm_certificate.alb.arn
}

output "certificate_pem" {
  description = "Certificat auto-signé (public), pour curl --cacert."
  value       = tls_self_signed_cert.alb.cert_pem
}

output "vpc_id" {
  description = "ID du VPC."
  value       = module.vpc.vpc_id
}
