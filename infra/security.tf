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
  #checkov:skip=CKV2_AWS_57:Rotacion automatica requiere Lambda dedicada en VPC y coordinacion con RDS Proxy; fuera de alcance del PMV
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

  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        Sid    = "EnableIAMUserPermissions"
        Effect = "Allow"
        Principal = {
          AWS = "arn:aws:iam::${data.aws_caller_identity.current.account_id}:root"
        }
        Action   = "kms:*"
        Resource = "*"
      },
      {
        Sid    = "AllowAWSBackupServiceEncryption"
        Effect = "Allow"
        Principal = {
          Service = "backup.amazonaws.com"
        }
        Action = [
          "kms:Encrypt",
          "kms:Decrypt",
          "kms:ReEncrypt*",
          "kms:GenerateDataKey*",
          "kms:DescribeKey"
        ]
        Resource = "*"
        Condition = {
          StringEquals = {
            "kms:ViaService" = "backup.us-east-1.amazonaws.com"
          }
        }
      },
      {
        Sid    = "AllowAWSBackupRoleUseOfKey"
        Effect = "Allow"
        Principal = {
          AWS = aws_iam_role.aws_backup.arn
        }
        Action = [
          "kms:Encrypt",
          "kms:Decrypt",
          "kms:ReEncrypt*",
          "kms:GenerateDataKey*",
          "kms:DescribeKey",
          "kms:CreateGrant"
        ]
        Resource = "*"
        Condition = {
          StringEquals = {
            "kms:ViaService" = "backup.us-east-1.amazonaws.com"
          }
        }
      },
      {
        Sid    = "AllowCloudWatchLogsDR"
        Effect = "Allow"
        Principal = {
          Service = "logs.us-east-1.amazonaws.com"
        }
        Action = [
          "kms:Encrypt*",
          "kms:Decrypt*",
          "kms:ReEncrypt*",
          "kms:GenerateDataKey*",
          "kms:Describe*"
        ]
        Resource = "*"
        Condition = {
          ArnLike = {
            "kms:EncryptionContext:aws:logs:arn" = "arn:aws:logs:us-east-1:${data.aws_caller_identity.current.account_id}:*"
          }
        }
      }
    ]
  })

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
  #checkov:skip=CKV_AWS_109:En Key Policies de KMS AWS exige resources = ["*"], aplica solo a esta llave
  #checkov:skip=CKV_AWS_111:El acceso root en Key Policies de KMS requiere kms:* sobre "*" para administrar la llave
  #checkov:skip=CKV_AWS_356:Las politicas de KMS usan "*" por diseno de AWS y los servicios estan limitados por Condition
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

  statement {
    sid       = "AllowCloudWatchLogs"
    actions   = ["kms:Encrypt*", "kms:Decrypt*", "kms:ReEncrypt*", "kms:GenerateDataKey*", "kms:Describe*"]
    resources = ["*"]

    principals {
      type        = "Service"
      identifiers = ["logs.${var.aws_region}.amazonaws.com"]
    }

    condition {
      test     = "ArnLike"
      variable = "kms:EncryptionContext:aws:logs:arn"
      values   = ["arn:aws:logs:${var.aws_region}:${data.aws_caller_identity.current.account_id}:*"]
    }
  }
}