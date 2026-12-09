data "aws_caller_identity" "current" {}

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
      }
    ]
  })

  tags = {
    Name = "${var.project_name}-kms-key-dr"
  }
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