terraform {
  required_version = ">= 1.10.0" # for S3 backend use_lockfile

  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = "6.12.0" # AppSync Events resources; review v6 changes in plans.
    }
    random = {
      source  = "hashicorp/random"
      version = "3.7.2"
    }
  }
}
