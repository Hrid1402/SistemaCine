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
  content = <<-EOT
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