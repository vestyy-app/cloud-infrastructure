# Remote state for the dev environment.
# Keep the existing state bucket so CI retains management of deployed resources.
# The bucket must exist before `terraform init` — see README "State backend".
terraform {
  backend "s3" {
    bucket       = "vestio-terraform-state-cac1"
    key          = "dev/terraform.tfstate"
    region       = "ca-central-1"
    encrypt      = true
    use_lockfile = true
  }
}
