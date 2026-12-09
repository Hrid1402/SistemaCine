//S3 Bucket
resource "aws_s3_bucket" "posters" {
  #checkov:skip=CKV_AWS_144:Ya tiene versionado y cache en CloudFront; replicacion cross-region duplica bucket y costos del PMV
  bucket        = var.s3_bucket_name
  force_destroy = true

  tags = {
    Name = "${var.project_name}-posters-bucket"
  }
}

resource "aws_s3_bucket_versioning" "posters_versioning" {
  bucket = aws_s3_bucket.posters.id
  versioning_configuration {
    status = "Enabled"
  }
}

resource "aws_s3_bucket_notification" "posters_notifications" {
  bucket      = aws_s3_bucket.posters.id
  eventbridge = true
}

resource "aws_s3_bucket_lifecycle_configuration" "posters_lifecycle" {
  bucket = aws_s3_bucket.posters.id

  rule {
    id     = "limpiar-versiones-antiguas"
    status = "Enabled"

    filter {}

    noncurrent_version_expiration {
      noncurrent_days = 30
    }

    abort_incomplete_multipart_upload {
      days_after_initiation = 7
    }
  }
}

//S3 Bucket Public Access Block
resource "aws_s3_bucket_public_access_block" "posters" {
  bucket                  = aws_s3_bucket.posters.id
  block_public_acls       = true
  block_public_policy     = true
  ignore_public_acls      = true
  restrict_public_buckets = true
}

//S3 Bucket Encryption
resource "aws_s3_bucket_server_side_encryption_configuration" "posters_encryption" {
  bucket = aws_s3_bucket.posters.id

  rule {
    apply_server_side_encryption_by_default {
      kms_master_key_id = aws_kms_key.main.key_id
      sse_algorithm     = "aws:kms"
    }
  }
}
//S3 Bucket Object
resource "aws_s3_object" "sample_poster" {
  for_each     = fileset("${path.module}/../assets/posters", "*")
  bucket       = aws_s3_bucket.posters.id
  key          = "posters/${each.value}"
  source       = "${path.module}/../assets/posters/${each.value}"
  content_type = endswith(each.value, ".png") ? "image/png" : "image/jpeg"
  etag         = filemd5("${path.module}/../assets/posters/${each.value}")
}

//Frontend estatico en S3 (config.js se genera dinamicamente abajo)
resource "aws_s3_object" "frontend_files" {
  for_each = setsubtract(fileset("${path.module}/../frontend", "*"), ["config.js"])
  bucket   = aws_s3_bucket.posters.id
  key      = each.value
  source   = "${path.module}/../frontend/${each.value}"
  content_type = (
    endswith(each.value, ".html") ? "text/html; charset=utf-8" :
    endswith(each.value, ".css") ? "text/css; charset=utf-8" :
    endswith(each.value, ".js") ? "application/javascript; charset=utf-8" :
    "application/octet-stream"
  )
  etag = filemd5("${path.module}/../frontend/${each.value}")
}

//Configuracion dinamica del frontend (Cognito Client ID)
resource "aws_s3_object" "frontend_config" {
  bucket       = aws_s3_bucket.posters.id
  key          = "config.js"
  content_type = "application/javascript; charset=utf-8"
  content      = <<-EOT
    window.CINESPOT_CONFIG = {
      apiBaseUrl: "",
      cognitoRegion: "${var.aws_region}",
      cognitoClientId: "${aws_cognito_user_pool_client.cine_app.id}"
    };
  EOT
}

//OAC s3 
data "aws_iam_policy_document" "s3_oac_policy" {
  statement {
    actions   = ["s3:GetObject"]
    resources = ["${aws_s3_bucket.posters.arn}/*"]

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

resource "aws_s3_bucket_policy" "posters_bucket_policy" {
  bucket = aws_s3_bucket.posters.id
  policy = data.aws_iam_policy_document.s3_oac_policy.json
}

resource "aws_s3_bucket_cors_configuration" "posters_cors" {
  bucket = aws_s3_bucket.posters.id

  cors_rule {
    allowed_headers = ["*"]
    allowed_methods = ["PUT", "GET", "HEAD"]
    allowed_origins = ["https://${var.domain_name}", "http://localhost:8080"]
    max_age_seconds = 3000
  }
}

// Bucket para registros de acceso S3
resource "aws_s3_bucket" "access_logs" {
  #checkov:skip=CKV_AWS_18:Bucket de destino de logs para evitar registros recursivos
  #checkov:skip=CKV_AWS_144:Bucket exclusivo de logs con ciclo de vida de 30 dias; no requiere replicacion cross-region
  #checkov:skip=CKV_AWS_145:SSE-S3 para entrega de registros de acceso S3
  #checkov:skip=CKV2_AWS_62:Bucket exclusivo para almacenamiento de logs

  bucket_prefix = "${var.project_name}-${var.environment}-logs-"
  force_destroy = true

  tags = {
    Name = "${var.project_name}-access-logs"
  }
}

resource "aws_s3_bucket_public_access_block" "access_logs" {
  bucket                  = aws_s3_bucket.access_logs.id
  block_public_acls       = true
  block_public_policy     = true
  ignore_public_acls      = true
  restrict_public_buckets = true
}

resource "aws_s3_bucket_versioning" "access_logs" {
  bucket = aws_s3_bucket.access_logs.id

  versioning_configuration {
    status = "Enabled"
  }
}

resource "aws_s3_bucket_server_side_encryption_configuration" "access_logs" {
  bucket = aws_s3_bucket.access_logs.id

  rule {
    apply_server_side_encryption_by_default {
      sse_algorithm = "AES256"
    }
  }
}

resource "aws_s3_bucket_lifecycle_configuration" "access_logs" {
  bucket = aws_s3_bucket.access_logs.id

  rule {
    id     = "limpiar-logs-antiguos"
    status = "Enabled"

    filter {}

    expiration {
      days = 30
    }

    noncurrent_version_expiration {
      noncurrent_days = 30
    }

    abort_incomplete_multipart_upload {
      days_after_initiation = 7
    }
  }
}

resource "aws_s3_bucket_policy" "access_logs" {
  bucket = aws_s3_bucket.access_logs.id

  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Effect = "Allow"
      Principal = {
        Service = "logging.s3.amazonaws.com"
      }
      Action   = "s3:PutObject"
      Resource = "${aws_s3_bucket.access_logs.arn}/s3/*"
      Condition = {
        ArnLike = {
          "aws:SourceArn" = aws_s3_bucket.posters.arn
        }
        StringEquals = {
          "aws:SourceAccount" = data.aws_caller_identity.current.account_id
        }
      }
    }]
  })
}

resource "aws_s3_bucket_logging" "posters_logging" {
  bucket        = aws_s3_bucket.posters.id
  target_bucket = aws_s3_bucket.access_logs.id
  target_prefix = "s3/"

  depends_on = [
    aws_s3_bucket_policy.access_logs,
    aws_s3_bucket_server_side_encryption_configuration.access_logs
  ]
}

// Bucket de logs de CloudFront
resource "aws_s3_bucket" "cloudfront_logs" {
  #checkov:skip=CKV_AWS_18:Bucket exclusivo de logs para evitar registros recursivos
  #checkov:skip=CKV_AWS_144:Bucket exclusivo de logs con ciclo de vida de 30 dias; no requiere replicacion cross-region
  #checkov:skip=CKV_AWS_145:Se utiliza cifrado SSE-S3 para los logs
  #checkov:skip=CKV2_AWS_62:Bucket exclusivo para almacenar logs

  bucket_prefix = "${var.project_name}-${var.environment}-cdn-logs-"
  force_destroy = true

  tags = {
    Name = "${var.project_name}-cloudfront-logs"
  }
}

resource "aws_s3_bucket_ownership_controls" "cloudfront_logs" {
  #checkov:skip=CKV2_AWS_65:CloudFront Legacy Logging requiere ACL habilitadas en el bucket de destino
  bucket = aws_s3_bucket.cloudfront_logs.id

  rule {
    object_ownership = "BucketOwnerPreferred"
  }
}

resource "aws_s3_bucket_acl" "cloudfront_logs" {
  depends_on = [
    aws_s3_bucket_ownership_controls.cloudfront_logs,
    aws_s3_bucket_public_access_block.cloudfront_logs
  ]
  bucket = aws_s3_bucket.cloudfront_logs.id
  acl    = "log-delivery-write"
}

resource "aws_s3_bucket_public_access_block" "cloudfront_logs" {
  bucket                  = aws_s3_bucket.cloudfront_logs.id
  block_public_acls       = true
  block_public_policy     = true
  ignore_public_acls      = true
  restrict_public_buckets = true
}

resource "aws_s3_bucket_versioning" "cloudfront_logs" {
  bucket = aws_s3_bucket.cloudfront_logs.id

  versioning_configuration {
    status = "Enabled"
  }
}

resource "aws_s3_bucket_server_side_encryption_configuration" "cloudfront_logs" {
  bucket = aws_s3_bucket.cloudfront_logs.id

  rule {
    apply_server_side_encryption_by_default {
      sse_algorithm = "AES256"
    }
  }
}

resource "aws_s3_bucket_lifecycle_configuration" "cloudfront_logs" {
  bucket = aws_s3_bucket.cloudfront_logs.id

  rule {
    id     = "limpiar-logs-cloudfront"
    status = "Enabled"

    filter {}

    expiration {
      days = 30
    }

    noncurrent_version_expiration {
      noncurrent_days = 30
    }

    abort_incomplete_multipart_upload {
      days_after_initiation = 7
    }
  }
}