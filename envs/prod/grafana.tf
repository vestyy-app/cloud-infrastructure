# Read metadata only. The token value is fetched by EC2, never by Terraform.
data "aws_secretsmanager_secret" "grafana_alloy" {
  name = "PROD/GRAFANA_ALLOY_TOKEN"
}

data "aws_kms_key" "grafana_alloy" {
  count  = try(coalesce(data.aws_secretsmanager_secret.grafana_alloy.kms_key_id, ""), "") == "" ? 0 : 1
  key_id = data.aws_secretsmanager_secret.grafana_alloy.kms_key_id
}

resource "aws_iam_role_policy" "grafana_alloy" {
  name = "grafana-alloy-secret"
  role = module.service_role.role_name
  policy = jsonencode({
    Version = "2012-10-17"
    Statement = concat([
      {
        Effect   = "Allow"
        Action   = "secretsmanager:GetSecretValue"
        Resource = data.aws_secretsmanager_secret.grafana_alloy.arn
      },
      ], [for key in data.aws_kms_key.grafana_alloy : {
        Effect   = "Allow"
        Action   = "kms:Decrypt"
        Resource = key.arn
        Condition = {
          StringEquals = {
            "kms:EncryptionContext:SecretARN" = data.aws_secretsmanager_secret.grafana_alloy.arn
          }
        }
    }])
  })
}
