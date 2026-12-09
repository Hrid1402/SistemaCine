data "aws_caller_identity" "current" {}

//Key Management Service
resource "aws_kms_key" "main" {
  description             = "Llave KMS para cifrar RDS, DynamoDB, S3, Secrets Manager y CloudWatch Logs"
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
        Sid    = "AllowCloudWatchLogsUseOfKey"
        Effect = "Allow"
        Principal = {
          Service = "logs.${var.aws_region}.amazonaws.com"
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
          ArnLike = {
            "kms:EncryptionContext:aws:logs:arn" = "arn:aws:logs:${var.aws_region}:${data.aws_caller_identity.current.account_id}:log-group:*"
          }
        }
      }
    ]
  })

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