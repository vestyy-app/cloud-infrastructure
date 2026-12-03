# Reuse the existing public zone; only dev asset records are managed here.
data "aws_route53_zone" "assets" {
  name         = "vestyy.com"
  private_zone = false
}

resource "aws_acm_certificate" "assets_edge" {
  provider = aws.us_east_1

  domain_name       = "dev.static.vestyy.com"
  validation_method = "DNS"

  lifecycle {
    create_before_destroy = true
  }
}

resource "aws_route53_record" "assets_certificate_validation" {
  zone_id = data.aws_route53_zone.assets.zone_id
  name    = one(aws_acm_certificate.assets_edge.domain_validation_options).resource_record_name
  type    = one(aws_acm_certificate.assets_edge.domain_validation_options).resource_record_type
  ttl     = 60
  records = [one(aws_acm_certificate.assets_edge.domain_validation_options).resource_record_value]
}

resource "aws_acm_certificate_validation" "assets_edge" {
  provider = aws.us_east_1

  certificate_arn         = aws_acm_certificate.assets_edge.arn
  validation_record_fqdns = [aws_route53_record.assets_certificate_validation.fqdn]
}

resource "aws_route53_record" "assets" {
  for_each = toset(["A", "AAAA"])

  zone_id = data.aws_route53_zone.assets.zone_id
  name    = "dev.static.vestyy.com"
  type    = each.value

  alias {
    name                   = aws_cloudfront_distribution.assets.domain_name
    zone_id                = aws_cloudfront_distribution.assets.hosted_zone_id
    evaluate_target_health = false
  }
}

resource "aws_cloudfront_origin_access_control" "assets" {
  name                              = "${module.assets_storage.bucket}-assets"
  description                       = "Signed read access to public image paths"
  origin_access_control_origin_type = "s3"
  signing_behavior                  = "always"
  signing_protocol                  = "sigv4"
}

resource "aws_cloudfront_cache_policy" "assets" {
  name        = "${module.assets_storage.bucket}-assets"
  min_ttl     = 0
  default_ttl = 86400
  max_ttl     = 31536000

  parameters_in_cache_key_and_forwarded_to_origin {
    enable_accept_encoding_gzip   = true
    enable_accept_encoding_brotli = true
    cookies_config {
      cookie_behavior = "none"
    }
    headers_config {
      # Separate cached responses by CORS origin; forward it to S3 as well.
      header_behavior = "whitelist"
      headers {
        items = ["Origin"]
      }
    }
    query_strings_config {
      query_string_behavior = "none"
    }
  }
}

resource "aws_cloudfront_distribution" "assets" {
  aliases         = ["dev.static.vestyy.com"]
  enabled         = true
  is_ipv6_enabled = true
  comment         = "${module.assets_storage.bucket} public images"
  http_version    = "http2and3"
  price_class     = "PriceClass_100"

  origin {
    domain_name              = module.assets_storage.bucket_regional_domain_name
    origin_id                = "assets-s3"
    origin_access_control_id = aws_cloudfront_origin_access_control.assets.id
  }

  default_cache_behavior {
    target_origin_id       = "assets-s3"
    viewer_protocol_policy = "redirect-to-https"
    allowed_methods        = ["GET", "HEAD"]
    cached_methods         = ["GET", "HEAD"]
    cache_policy_id        = aws_cloudfront_cache_policy.assets.id
    compress               = true
  }

  # Avoid retaining access failures while new images are being generated.
  dynamic "custom_error_response" {
    for_each = toset([403, 404])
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
    acm_certificate_arn      = aws_acm_certificate_validation.assets_edge.certificate_arn
    ssl_support_method       = "sni-only"
    minimum_protocol_version = "TLSv1.2_2021"
  }
}
