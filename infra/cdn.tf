//OAC
resource "aws_cloudfront_origin_access_control" "s3_oac" {
  name                              = "s3-oac-${var.environment}"
  description                       = "OAC para acceso seguro al bucket de posters"
  origin_access_control_origin_type = "s3"
  signing_behavior                  = "always"
  signing_protocol                  = "sigv4"
}

data "aws_cloudfront_response_headers_policy" "security_headers" {
  name = "Managed-SecurityHeadersPolicy"
}

//Distribución Cloudfront
resource "aws_cloudfront_distribution" "cine_cdn" {
  #checkov:skip=CKV2_AWS_47:cine_waf ya incluye AWSManagedRulesKnownBadInputsRuleSet (Checkov no resuelve el cruce con provider aws.dr)
  #checkov:skip=CKV2_AWS_32:Ya usa Managed-SecurityHeadersPolicy mediante data source (Checkov no resuelve el ID estaticamente)
  #checkov:skip=CKV_AWS_310:Origin Failover requiere duplicar el bucket S3 y OAC en otra region; S3 + cache en borde cubre la disponibilidad del PMV
  enabled             = true
  is_ipv6_enabled     = true
  comment             = "CDN SistemaCine - ${var.environment}"
  default_root_object = "index.html"
  aliases             = [var.domain_name]

    logging_config {
    include_cookies = false
    bucket          = aws_s3_bucket.cloudfront_logs.bucket_domain_name
    prefix          = "cloudfront/"
  }

  depends_on = [
    aws_s3_bucket_ownership_controls.cloudfront_logs,
    aws_s3_bucket_acl.cloudfront_logs,
    aws_s3_bucket_public_access_block.cloudfront_logs,
    aws_s3_bucket_server_side_encryption_configuration.cloudfront_logs
  ]

  //Asociar WAFv2 a Cloudfront
  web_acl_id = aws_wafv2_web_acl.cine_waf.arn

  //Origen 1: S3
  origin {
    domain_name              = aws_s3_bucket.posters.bucket_regional_domain_name
    origin_id                = "S3Origin"
    origin_access_control_id = aws_cloudfront_origin_access_control.s3_oac.id
  }

  //Origen 2: API Gateway
  origin {
    domain_name = replace(aws_apigatewayv2_api.cine_api.api_endpoint, "https://", "")
    origin_id   = "ApiGatewayOrigin"

    custom_origin_config {
      http_port              = 80
      https_port             = 443
      origin_protocol_policy = "https-only"
      origin_ssl_protocols   = ["TLSv1.2"]
    }
  }

  //Comportamiento por Defecto: Frontend estático en S3
  default_cache_behavior {
    target_origin_id           = "S3Origin"
    viewer_protocol_policy     = "redirect-to-https"
    allowed_methods            = ["GET", "HEAD", "OPTIONS"]
    cached_methods             = ["GET", "HEAD"]
    response_headers_policy_id = data.aws_cloudfront_response_headers_policy.security_headers.id

    forwarded_values {
      query_string = false
      cookies {
        forward = "none"
      }
    }

    min_ttl     = 0
    default_ttl = local.cfg.cf_default_ttl
    max_ttl     = local.cfg.cf_max_ttl
  }

  //Comportamiento para rutas de API Gateway (/api/* sin caché)
  ordered_cache_behavior {
    path_pattern               = "/api/*"
    target_origin_id           = "ApiGatewayOrigin"
    viewer_protocol_policy     = "redirect-to-https"
    allowed_methods            = ["DELETE", "GET", "HEAD", "OPTIONS", "PATCH", "POST", "PUT"]
    cached_methods             = ["GET", "HEAD"]
    response_headers_policy_id = data.aws_cloudfront_response_headers_policy.security_headers.id

    forwarded_values {
      query_string = true
      headers      = ["Authorization"]
      cookies {
        forward = "all"
      }
    }

    min_ttl     = 0
    default_ttl = 0
    max_ttl     = 0
  }

  //Comportamiento ordenado para imágenes S3
  ordered_cache_behavior {
    path_pattern               = "/posters/*"
    target_origin_id           = "S3Origin"
    viewer_protocol_policy     = "redirect-to-https"
    allowed_methods            = ["GET", "HEAD", "OPTIONS"]
    cached_methods             = ["GET", "HEAD"]
    response_headers_policy_id = data.aws_cloudfront_response_headers_policy.security_headers.id

    forwarded_values {
      query_string = false
      cookies {
        forward = "none"
      }
    }

    min_ttl     = 0
    default_ttl = 3600
    max_ttl     = 86400
  }

  restrictions {
    geo_restriction {
      restriction_type = "whitelist"
      locations =["PE", "BR", "US", "AR", "CL", "CO", "EC", "BO", "MX", "UY", "PY", "VE", "ES", "CA"]
    }
  }

  viewer_certificate {
    acm_certificate_arn      = aws_acm_certificate_validation.cert.certificate_arn
    ssl_support_method       = "sni-only"
    minimum_protocol_version = "TLSv1.2_2021"
  }
}

//AWS WAFv2 Web ACL
resource "aws_wafv2_web_acl" "cine_waf" {
  provider = aws.dr
  name     = "cine-waf-acl-${var.environment}"
  scope    = "CLOUDFRONT"

  default_action {
    allow {}
  }

  //Regla 1 Rate Limiting
  rule {
    name     = "RateLimitRule"
    priority = 1

    action {
      block {}
    }

    statement {
      rate_based_statement {
        limit              = local.cfg.waf_rate_limit
        aggregate_key_type = "IP"
      }
    }

    visibility_config {
      cloudwatch_metrics_enabled = true
      metric_name                = "RateLimitRuleMetric"
      sampled_requests_enabled   = true
    }
  }

  //Regla 2
  rule {
    name     = "AWSManagedRulesCommonRuleSet"
    priority = 2

    override_action {
      none {}
    }

    statement {
      managed_rule_group_statement {
        vendor_name = "AWS"
        name        = "AWSManagedRulesCommonRuleSet"
      }
    }

    visibility_config {
      cloudwatch_metrics_enabled = true
      metric_name                = "AWSManagedRulesCommonRuleSetMetric"
      sampled_requests_enabled   = true
    }
  }

  //Regla 3: Proteccion contra vulnerabilidades conocidas (Log4j2 / CVE)
  rule {
    name     = "AWSManagedRulesKnownBadInputsRuleSet"
    priority = 3

    override_action {
      none {}
    }

    statement {
      managed_rule_group_statement {
        vendor_name = "AWS"
        name        = "AWSManagedRulesKnownBadInputsRuleSet"
      }
    }

    visibility_config {
      cloudwatch_metrics_enabled = true
      metric_name                = "AWSManagedRulesKnownBadInputsMetric"
      sampled_requests_enabled   = true
    }
  }

  visibility_config {
    cloudwatch_metrics_enabled = true
    metric_name                = "cineWafMetric"
    sampled_requests_enabled   = true
  }
}

resource "aws_cloudwatch_log_group" "waf_logs" {
  provider          = aws.dr
  name              = "aws-waf-logs-${var.project_name}-${var.environment}"
  retention_in_days = local.cfg.log_retention_days
  kms_key_id        = aws_kms_key.dr.arn
}

resource "aws_wafv2_web_acl_logging_configuration" "cine_waf_logs" {
  provider                = aws.dr
  log_destination_configs = [aws_cloudwatch_log_group.waf_logs.arn]
  resource_arn            = aws_wafv2_web_acl.cine_waf.arn
}