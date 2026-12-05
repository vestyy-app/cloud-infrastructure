mock_provider "aws" {}

variables {
  bucket_name = "test-assets"
}

override_resource {
  target          = aws_s3_bucket.this
  override_during = plan
  values = {
    arn                         = "arn:aws:s3:::test-assets"
    bucket_regional_domain_name = "test-assets.s3.ca-central-1.amazonaws.com"
  }
}

run "prod_private_origin" {
  command = plan
  variables {
    cloudfront_distribution_arn = "arn:aws:cloudfront::123456789012:distribution/TEST"
  }

  assert {
    condition = (
      aws_s3_bucket_public_access_block.this.block_public_policy &&
      aws_s3_bucket_public_access_block.this.restrict_public_buckets &&
      alltrue([for statement in jsondecode(aws_s3_bucket_policy.public_listing_images.policy).Statement :
        statement.Principal.Service == "cloudfront.amazonaws.com" &&
        statement.Condition.StringEquals["AWS:SourceArn"] == "arn:aws:cloudfront::123456789012:distribution/TEST" &&
        statement.Action == "s3:GetObject"
      ])
    )
    error_message = "Block anonymous S3 reads and restrict read grants to this CloudFront distribution."
  }

  assert {
    condition = (
      length(jsondecode(aws_s3_bucket_policy.public_listing_images.policy).Statement[0].Resource) == 6 &&
      length(jsondecode(aws_s3_bucket_policy.public_listing_images.policy).Statement[1].Resource) == 3 &&
      alltrue(flatten([for statement in slice(jsondecode(aws_s3_bucket_policy.public_listing_images.policy).Statement, 0, 2) :
        [for path in statement.Resource : !endswith(path, "/*") && !strcontains(path, "/static/")]
      ]))
    )
    error_message = "Retain the existing image allowlist without exposing other bucket contents."
  }

  assert {
    condition = (
      length(jsondecode(aws_s3_bucket_policy.public_listing_images.policy).Statement) == 3 &&
      jsondecode(aws_s3_bucket_policy.public_listing_images.policy).Statement[2].Sid == "ReadPublicStaticAssets" &&
      jsondecode(aws_s3_bucket_policy.public_listing_images.policy).Statement[2].Resource == ["arn:aws:s3:::test-assets/static/*"]
    )
    error_message = "Allow static assets through the distribution without granting access to other prefixes."
  }

}

run "without_cloudfront_direct_s3" {
  command = plan

  assert {
    condition = (
      !aws_s3_bucket_public_access_block.this.block_public_policy &&
      !aws_s3_bucket_public_access_block.this.restrict_public_buckets &&
      alltrue([for statement in jsondecode(aws_s3_bucket_policy.public_listing_images.policy).Statement :
        statement.Principal.AWS == "*" && !contains(keys(statement), "Condition")
      ])
    )
    error_message = "Without a CloudFront ARN the module retains its direct S3 public image access."
  }
}
