locals {
  cors_rule = {
    allowed_headers = ["*"]
    allowed_methods = ["GET", "PUT", "POST", "HEAD"]
    allowed_origins = var.cors_allowed_origins
    expose_headers  = ["ETag"]
    max_age_seconds = 3000
  }
}

resource "aws_s3_bucket" "this" {
  bucket        = var.bucket_name
  force_destroy = false

  lifecycle {
    prevent_destroy = true
  }
}

resource "aws_s3_bucket_versioning" "this" {
  bucket = aws_s3_bucket.this.id

  versioning_configuration {
    status = "Enabled"
  }
}

resource "aws_s3_bucket_server_side_encryption_configuration" "this" {
  bucket = aws_s3_bucket.this.id

  rule {
    apply_server_side_encryption_by_default {
      sse_algorithm = "AES256"
    }
    bucket_key_enabled = true
  }
}

resource "aws_s3_bucket_public_access_block" "this" {
  bucket = aws_s3_bucket.this.id

  block_public_acls       = true
  block_public_policy     = var.cloudfront_distribution_arn != null
  ignore_public_acls      = true
  restrict_public_buckets = var.cloudfront_distribution_arn != null
}

resource "aws_s3_bucket_policy" "public_listing_images" {
  bucket = aws_s3_bucket.this.id

  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [for statement in [{
      Sid    = "ReadPublicListingImages"
      Effect = "Allow"
      Action = "s3:GetObject"
      Resource = [
        "${aws_s3_bucket.this.arn}/listings/????????-????-????-????-????????????/????????-????-????-????-????????????.webp",
        "${aws_s3_bucket.this.arn}/listings/????????-????-????-????-????????????/????????-????-????-????-????????????_thumbnail.webp",
        "${aws_s3_bucket.this.arn}/listings/????????-????-????-????-????????????/????????-????-????-????-????????????_thumbnail_mobile.webp",
        "${aws_s3_bucket.this.arn}/listings/*/*/original.webp",
        "${aws_s3_bucket.this.arn}/listings/*/*/original-thumbnail.webp",
        "${aws_s3_bucket.this.arn}/listings/*/*/original-thumbnail-mobile.webp",
      ]
      # Avatars are public. Limit access to the dedicated profile-image path;
      # other objects under users/ remain private.
      }, {
      Sid    = "ReadPublicProfileImages"
      Effect = "Allow"
      Action = "s3:GetObject"
      Resource = [for extension in ["jpg", "png", "webp"] :
        "${aws_s3_bucket.this.arn}/users/????????-????-????-????-????????????/profile/????????-????-????-????-????????????.${extension}"
      ]
      }, {
      Sid      = "ReadPublicStaticAssets"
      Effect   = "Allow"
      Action   = "s3:GetObject"
      Resource = ["${aws_s3_bucket.this.arn}/static/*"]
      }] : merge(statement, {
      Principal = var.cloudfront_distribution_arn != null ? { Service = "cloudfront.amazonaws.com" } : { AWS = "*" }
      }, var.cloudfront_distribution_arn != null ? {
      Condition = {
        StringEquals = { "AWS:SourceArn" = var.cloudfront_distribution_arn }
      }
    } : {})]
  })

  depends_on = [aws_s3_bucket_public_access_block.this]
}

resource "aws_s3_bucket_ownership_controls" "this" {
  bucket = aws_s3_bucket.this.id

  rule {
    object_ownership = "BucketOwnerEnforced"
  }
}

resource "aws_s3_bucket_cors_configuration" "this" {
  bucket = aws_s3_bucket.this.id

  cors_rule {
    allowed_headers = local.cors_rule.allowed_headers
    allowed_methods = local.cors_rule.allowed_methods
    allowed_origins = local.cors_rule.allowed_origins
    expose_headers  = local.cors_rule.expose_headers
    max_age_seconds = local.cors_rule.max_age_seconds
  }
}

resource "aws_s3_bucket_lifecycle_configuration" "this" {
  bucket = aws_s3_bucket.this.id

  depends_on = [aws_s3_bucket_versioning.this]

  rule {
    id     = "expire-noncurrent-versions"
    status = "Enabled"

    filter {}

    noncurrent_version_expiration {
      noncurrent_days = var.noncurrent_version_expiration_days
    }
  }

  rule {
    id     = "abort-incomplete-multipart-uploads"
    status = "Enabled"

    filter {}

    abort_incomplete_multipart_upload {
      days_after_initiation = 7
    }
  }
}

# Zero-byte placeholders so the prefixes render as folders in the console.
resource "aws_s3_object" "folders" {
  for_each = var.create_folder_placeholders ? toset(var.folder_prefixes) : toset([])

  bucket  = aws_s3_bucket.this.id
  key     = each.value
  content = ""
}
