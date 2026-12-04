provider "aws" {
  region = var.aws_region

  default_tags {
    tags = {
      Project     = "vestyy"
      Environment = "prod"
      ManagedBy   = "terraform"
      Repository  = "aws-infra"
    }
  }
}

# CloudFront viewer certificates must be issued in us-east-1.
provider "aws" {
  alias  = "us_east_1"
  region = "us-east-1"

  default_tags {
    tags = {
      Project     = "vestyy"
      Environment = "prod"
      ManagedBy   = "terraform"
      Repository  = "aws-infra"
    }
  }
}
