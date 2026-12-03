variable "name" {
  type = string
}
variable "image_uri" {
  type = string
}
variable "resend_secret" {
  type = object({ arn = string, kms_key_id = string })
}
variable "email_from" {
  type    = string
  default = "Vestyy <onboarding@vestyy.com>"
}
variable "site_url" {
  type    = string
  default = "https://vestyy.com"
}
