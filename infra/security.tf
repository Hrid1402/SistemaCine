data "aws_caller_identity" "current" {}

//Key Management Service
resource "aws_kms_key" "main" {
  description             = "Llave KMS para cifrar RDS, DynamoDB, S3 y Secrets Manager"
  deletion_window_in_days = 7
  enable_key_rotation     = true
  policy                  = data.aws_iam_policy_document.kms_key_policy.json

  tags = {
    Name = "${var.project_name}-kms-key"
  }
}

resource "aws_kms_alias" "main" {
  name          = "alias/${var.project_name}-kms-key"
  target_key_id = aws_kms_key.main.key_id
}

//Secrets Manager
resource "aws_secretsmanager_secret" "db_secret" {
  name                    = "${var.project_name}-db-credentials"
  description             = "Credenciales de conexion hacia las bases de datos"
  kms_key_id              = aws_kms_key.main.key_id
  recovery_window_in_days = 0

  tags = {
    Name = "${var.project_name}-db-secret"
  }
}

//Key Management Service - Secondary region
resource "aws_kms_key" "dr" {
  provider                = aws.dr
  description             = "Llave KMS en region secundaria para cifrar copias de AWS Backup"
  deletion_window_in_days = 7
  enable_key_rotation     = true
  tags = {
    Name = "${var.project_name}-kms-key-dr"
  }
}

resource "aws_kms_alias" "dr" {
  provider      = aws.dr
  name          = "alias/${var.project_name}-kms-key-dr"
  target_key_id = aws_kms_key.dr.key_id
}

//Key KMS
data "aws_iam_policy_document" "kms_key_policy" {
  statement {
    sid       = "EnableIAMUserPermissions"
    actions   = ["kms:*"]
    resources = ["*"]

    principals {
      type        = "AWS"
      identifiers = ["arn:aws:iam::${data.aws_caller_identity.current.account_id}:root"]
    }
  }

  statement {
    sid       = "AllowCloudFrontDecrypt"
    actions   = ["kms:Decrypt", "kms:Encrypt", "kms:GenerateDataKey*", "kms:DescribeKey"]
    resources = ["*"]

    principals {
      type        = "Service"
      identifiers = ["cloudfront.amazonaws.com"]
    }

    condition {
      test     = "StringEquals"
      variable = "AWS:SourceArn"
      values   = [aws_cloudfront_distribution.cine_cdn.arn]
    }
  }
}