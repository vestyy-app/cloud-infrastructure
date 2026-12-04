# Reuse the registered domain's zone; do not recreate the zone or registration.
data "aws_route53_zone" "backend" {
  name         = var.backend_hosted_zone_name
  private_zone = false
}

resource "aws_acm_certificate" "backend" {
  domain_name       = var.backend_domain_name
  validation_method = "DNS"

  lifecycle {
    create_before_destroy = true
  }
}

resource "aws_acm_certificate" "backend_edge" {
  provider = aws.us_east_1

  domain_name       = var.backend_domain_name
  validation_method = "DNS"

  lifecycle {
    create_before_destroy = true
  }
}

locals {
  # ACM uses the same validation CNAME for the same hostname/account across
  # regions. A single resource owns that record for both managed certificates.
  backend_certificate_validation = one(aws_acm_certificate.backend.domain_validation_options)
}

resource "aws_route53_record" "backend_certificate_validation" {
  zone_id = data.aws_route53_zone.backend.zone_id
  name    = local.backend_certificate_validation.resource_record_name
  type    = local.backend_certificate_validation.resource_record_type
  ttl     = 60
  records = [local.backend_certificate_validation.resource_record_value]
}

resource "aws_acm_certificate_validation" "backend" {
  certificate_arn         = aws_acm_certificate.backend.arn
  validation_record_fqdns = [aws_route53_record.backend_certificate_validation.fqdn]
}

resource "aws_acm_certificate_validation" "backend_edge" {
  provider = aws.us_east_1

  certificate_arn         = aws_acm_certificate.backend_edge.arn
  validation_record_fqdns = [aws_route53_record.backend_certificate_validation.fqdn]
}

# The prefix list admits CloudFront infrastructure; this secret ensures only
# our distribution's requests are forwarded by the ALB listener.
resource "random_password" "backend_origin" {
  length  = 48
  special = false
}

data "aws_cloudfront_cache_policy" "backend" {
  name = "Managed-CachingDisabled"
}

data "aws_cloudfront_origin_request_policy" "backend" {
  # Forward Authorization, cookies, query strings and Host. The forwarded Host
  # matches the ALB certificate for api.vestyy.com even though the connection
  # uses the ALB's AWS DNS name, avoiding a DNS loop through CloudFront.
  name = "Managed-AllViewer"
}

resource "aws_cloudfront_distribution" "backend" {
  enabled         = true
  is_ipv6_enabled = true
  aliases         = [var.backend_domain_name]
  comment         = "Production backend API"
  http_version    = "http2and3"
  price_class     = "PriceClass_100"
  web_acl_id      = aws_wafv2_web_acl.backend.arn

  origin {
    domain_name = module.backend.alb_dns_name
    origin_id   = "backend-alb"

    custom_header {
      name  = "X-Vestyy-Origin-Verify"
      value = random_password.backend_origin.result
    }

    custom_origin_config {
      http_port              = 80
      https_port             = 443
      origin_protocol_policy = "https-only"
      origin_ssl_protocols   = ["TLSv1.2"]
    }
  }

  default_cache_behavior {
    target_origin_id         = "backend-alb"
    viewer_protocol_policy   = "redirect-to-https"
    allowed_methods          = ["DELETE", "GET", "HEAD", "OPTIONS", "PATCH", "POST", "PUT"]
    cached_methods           = ["GET", "HEAD"]
    cache_policy_id          = data.aws_cloudfront_cache_policy.backend.id
    origin_request_policy_id = data.aws_cloudfront_origin_request_policy.backend.id
    compress                 = true
  }

  # CloudFront's separate default error cache must also be disabled for an API.
  dynamic "custom_error_response" {
    for_each = toset([400, 403, 404, 405, 414, 416, 500, 501, 502, 503, 504])
    content {
      error_code            = custom_error_response.value
      error_caching_min_ttl = 0
    }
  }

  restrictions {
    geo_restriction {
      restriction_type = "none"
    }
  }

  viewer_certificate {
    acm_certificate_arn      = aws_acm_certificate_validation.backend_edge.certificate_arn
    ssl_support_method       = "sni-only"
    minimum_protocol_version = "TLSv1.2_2021"
  }

  # Do not publish the distribution until the ALB's TLS listener/header rule exists.
  depends_on = [module.backend]
}

resource "aws_route53_record" "backend" {
  for_each = toset(["A", "AAAA"])

  zone_id = data.aws_route53_zone.backend.zone_id
  name    = var.backend_domain_name
  type    = each.value

  alias {
    name                   = aws_cloudfront_distribution.backend.domain_name
    zone_id                = aws_cloudfront_distribution.backend.hosted_zone_id
    evaluate_target_health = false
  }
}
