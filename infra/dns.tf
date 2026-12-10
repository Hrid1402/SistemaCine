//ACM en us-east-1
resource "aws_acm_certificate" "cert" {
  provider          = aws.dr
  domain_name       = var.domain_name
  validation_method = "DNS"

  tags = {
    Environment = var.environment
  }

  lifecycle {
    create_before_destroy = true
  }
}

//Zona host en Route 53
resource "aws_route53_zone" "main" {
  #checkov:skip=CKV2_AWS_38:Subdominio delegado desde Cloudflare; activar DNSSEC sin DS sincronizado en cada apply/destroy rompe la resolucion DNS
  name = var.domain_name
}

//Delegacion automatica de los 4 NS de Route 53 en Cloudflare
resource "cloudflare_record" "route53_ns" {
  count   = var.cloudflare_zone_id != "" ? 4 : 0
  zone_id = var.cloudflare_zone_id
  name    = var.domain_name
  type    = "NS"
  content = aws_route53_zone.main.name_servers[count.index]
  ttl     = 60
}

resource "aws_cloudwatch_log_group" "route53_query_logs" {
  provider          = aws.dr
  name              = "/aws/route53/${var.domain_name}"
  retention_in_days = local.cfg.log_retention_days
  kms_key_id        = aws_kms_key.dr.arn
}

data "aws_iam_policy_document" "route53_query_logging_policy" {
  statement {
    actions = [
      "logs:CreateLogStream",
      "logs:PutLogEvents",
    ]
    resources = ["arn:aws:logs:us-east-1:${data.aws_caller_identity.current.account_id}:log-group:/aws/route53/*"]
    principals {
      type        = "Service"
      identifiers = ["route53.amazonaws.com"]
    }
  }
}

resource "aws_cloudwatch_log_resource_policy" "route53_query_logging_policy" {
  provider        = aws.dr
  policy_document = data.aws_iam_policy_document.route53_query_logging_policy.json
  policy_name     = "${var.project_name}-route53-query-logging-policy"
}

resource "aws_route53_query_log" "main" {
  depends_on               = [aws_cloudwatch_log_resource_policy.route53_query_logging_policy]
  cloudwatch_log_group_arn = aws_cloudwatch_log_group.route53_query_logs.arn
  zone_id                  = aws_route53_zone.main.zone_id
}

//Validacion DNS del certificado ACM
resource "aws_route53_record" "cert_validation" {
  allow_overwrite = true
  name            = tolist(aws_acm_certificate.cert.domain_validation_options)[0].resource_record_name
  records         = [tolist(aws_acm_certificate.cert.domain_validation_options)[0].resource_record_value]
  ttl             = 60
  type            = tolist(aws_acm_certificate.cert.domain_validation_options)[0].resource_record_type
  zone_id         = aws_route53_zone.main.zone_id
}

resource "aws_acm_certificate_validation" "cert" {
  provider                = aws.dr
  certificate_arn         = aws_acm_certificate.cert.arn
  validation_record_fqdns = [aws_route53_record.cert_validation.fqdn]
  depends_on              = [cloudflare_record.route53_ns]
}

//Health Check Route 53
resource "aws_route53_health_check" "cloudfront_health_check" {
  fqdn              = aws_cloudfront_distribution.cine_cdn.domain_name
  port              = 443
  type              = "HTTPS"
  resource_path     = "/api/cartelera"
  failure_threshold = 3
  request_interval  = 30

  tags = {
    Name = "cine-cloudfront_health_check"
  }
}

//Registro Alias en Route 53 a Cloudfront
resource "aws_route53_record" "root" {
  zone_id = aws_route53_zone.main.zone_id
  name    = var.domain_name
  type    = "A"

  alias {
    name                   = aws_cloudfront_distribution.cine_cdn.domain_name
    zone_id                = aws_cloudfront_distribution.cine_cdn.hosted_zone_id
    evaluate_target_health = false
  }
}