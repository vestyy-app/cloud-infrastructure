# AppSync provisions its own CloudFront distribution for both Events endpoints.
# Its certificate must be issued in us-east-1, regardless of the API region.
resource "aws_acm_certificate" "events" {
  provider = aws.us_east_1

  domain_name       = var.domain_name
  validation_method = "DNS"

  lifecycle {
    create_before_destroy = true
  }
}

resource "aws_route53_record" "certificate_validation" {
  zone_id = var.hosted_zone_id
  name    = one(aws_acm_certificate.events.domain_validation_options).resource_record_name
  type    = one(aws_acm_certificate.events.domain_validation_options).resource_record_type
  ttl     = 60
  records = [one(aws_acm_certificate.events.domain_validation_options).resource_record_value]
}

resource "aws_acm_certificate_validation" "events" {
  provider = aws.us_east_1

  certificate_arn         = aws_acm_certificate.events.arn
  validation_record_fqdns = [aws_route53_record.certificate_validation.fqdn]
}

resource "aws_appsync_domain_name" "events" {
  domain_name     = var.domain_name
  certificate_arn = aws_acm_certificate_validation.events.certificate_arn
}

resource "aws_appsync_domain_name_api_association" "events" {
  api_id      = aws_appsync_api.this.api_id
  domain_name = aws_appsync_domain_name.events.domain_name
}

resource "aws_route53_record" "events" {
  zone_id = var.hosted_zone_id
  name    = var.domain_name
  type    = "CNAME"
  ttl     = 60
  records = [aws_appsync_domain_name.events.appsync_domain_name]

  depends_on = [aws_appsync_domain_name_api_association.events]
}
