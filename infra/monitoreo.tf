resource "aws_cloudwatch_log_group" "cartelera" {
  name              = "/aws/lambda/cine-get-billboard"
  retention_in_days = local.cfg.log_retention_days
  kms_key_id        = aws_kms_key.main.arn
}

resource "aws_cloudwatch_log_group" "reservar" {
  name              = "/aws/lambda/cine-book-seat"
  retention_in_days = local.cfg.log_retention_days
  kms_key_id        = aws_kms_key.main.arn
}

resource "aws_cloudwatch_log_group" "pagar" {
  name              = "/aws/lambda/cine-process-payment"
  retention_in_days = local.cfg.log_retention_days
  kms_key_id        = aws_kms_key.main.arn
}

resource "aws_cloudwatch_log_group" "init_db" {
  name              = "/aws/lambda/cine-init-db"
  retention_in_days = local.cfg.log_retention_days
  kms_key_id        = aws_kms_key.main.arn
}

resource "aws_cloudwatch_metric_alarm" "lambda_errors" {
  alarm_name          = "${var.project_name}-lambda-errors"
  alarm_description   = "Errores acumulados en las Lambdas de cartelera, reserva, pago y administración"
  comparison_operator = "GreaterThanOrEqualToThreshold"
  evaluation_periods  = 1
  threshold           = 1
  treat_missing_data  = "notBreaching"
  alarm_actions       = [aws_sns_topic.alertas.arn]

  metric_query {
    id          = "total"
    expression  = "SUM(METRICS())"
    label       = "Errores totales de las Lambdas"
    return_data = true
  }

  metric_query {
    id          = "cartelera"
    return_data = false
    metric {
      metric_name = "Errors"
      namespace   = "AWS/Lambda"
      period      = 300
      stat        = "Sum"
      dimensions = {
        FunctionName = aws_lambda_function.get_billboard.function_name
      }
    }
  }

  metric_query {
    id          = "reservar"
    return_data = false
    metric {
      metric_name = "Errors"
      namespace   = "AWS/Lambda"
      period      = 300
      stat        = "Sum"
      dimensions = {
        FunctionName = aws_lambda_function.book_seat.function_name
      }
    }
  }

  metric_query {
    id          = "pagar"
    return_data = false
    metric {
      metric_name = "Errors"
      namespace   = "AWS/Lambda"
      period      = 300
      stat        = "Sum"
      dimensions = {
        FunctionName = aws_lambda_function.process_payment.function_name
      }
    }
  }

  metric_query {
    id          = "admin"
    return_data = false
    metric {
      metric_name = "Errors"
      namespace   = "AWS/Lambda"
      period      = 300
      stat        = "Sum"
      dimensions = {
        FunctionName = aws_lambda_function.manage_admin.function_name
      }
    }
  }
}

resource "aws_cloudwatch_dashboard" "cine_dashboard" {
  dashboard_name = "${var.project_name}-lambda-dashboard"

  dashboard_body = jsonencode({
    widgets = [
      {
        type   = "metric"
        x      = 0
        y      = 0
        width  = 12
        height = 6
        properties = {
          title   = "Invocaciones Lambda"
          region  = var.aws_region
          view    = "timeSeries"
          period  = 300
          stat    = "Sum"
          stacked = false
          metrics = [
            ["AWS/Lambda", "Invocations", "FunctionName", aws_lambda_function.get_billboard.function_name, { label = "Cartelera" }],
            ["AWS/Lambda", "Invocations", "FunctionName", aws_lambda_function.book_seat.function_name, { label = "Reservar" }],
            ["AWS/Lambda", "Invocations", "FunctionName", aws_lambda_function.process_payment.function_name, { label = "Pagar" }]
          ]
        }
      },
      {
        type   = "metric"
        x      = 12
        y      = 0
        width  = 12
        height = 6
        properties = {
          title   = "Errores Lambda"
          region  = var.aws_region
          view    = "timeSeries"
          period  = 300
          stat    = "Sum"
          stacked = false
          metrics = [
            ["AWS/Lambda", "Errors", "FunctionName", aws_lambda_function.get_billboard.function_name, { label = "Cartelera" }],
            ["AWS/Lambda", "Errors", "FunctionName", aws_lambda_function.book_seat.function_name, { label = "Reservar" }],
            ["AWS/Lambda", "Errors", "FunctionName", aws_lambda_function.process_payment.function_name, { label = "Pagar" }]
          ]
        }
      }
    ]
  })
}

output "api_gateway_url" {
  description = "URL base del HTTP API de CinemaSpot"
  value       = aws_apigatewayv2_stage.default.invoke_url
}

output "cognito_user_pool_id" {
  description = "ID del User Pool de Cognito"
  value       = aws_cognito_user_pool.cine_users.id
}

output "cognito_app_client_id" {
  description = "ID del App Client para autenticar usuarios desde Postman"
  value       = aws_cognito_user_pool_client.cine_app.id
}

output "cognito_region" {
  description = "Region del User Pool de Cognito"
  value       = var.aws_region
}
resource "aws_sqs_queue" "dlq" {
  name                      = "${var.project_name}-cola-errores"
  message_retention_seconds = 1209600 # 14 days
  kms_master_key_id         = aws_kms_key.main.key_id
  tags = {
    Name = "${var.project_name}-cola-errores"
  }
}

resource "aws_sqs_queue" "compras" {
  name                       = "${var.project_name}-cola-compras"
  visibility_timeout_seconds = 30
  message_retention_seconds  = 86400 # 1 day
  kms_master_key_id          = aws_kms_key.main.key_id
  redrive_policy = jsonencode({
    deadLetterTargetArn = aws_sqs_queue.dlq.arn
    maxReceiveCount     = 3
  })
  tags = {
    Name = "${var.project_name}-cola-compras"
  }
}

//SNS (Separado por audiencia: alertas tecnicas vs confirmaciones de clientes)
resource "aws_sns_topic" "alertas" {
  name              = "${var.project_name}-alertas-sns"
  kms_master_key_id = aws_kms_key.main.key_id
  tags = {
    Name = "${var.project_name}-alertas-sns"
  }
}

resource "aws_sns_topic" "confirmaciones" {
  name              = "${var.project_name}-confirmaciones-sns"
  kms_master_key_id = aws_kms_key.main.key_id
  tags = {
    Name = "${var.project_name}-confirmaciones-sns"
  }
}

resource "aws_cloudwatch_metric_alarm" "dlq_messages_alarm" {
  alarm_name          = "${var.project_name}-dlq-errors-alarm"
  alarm_description   = "Alerta inmediata cuando un pago falla sus 3 intentos e ingresa a la Cola de errores"
  comparison_operator = "GreaterThanOrEqualToThreshold"
  evaluation_periods  = 1
  metric_name         = "ApproximateNumberOfMessagesVisible"
  namespace           = "AWS/SQS"
  period              = 60
  statistic           = "Sum"
  threshold           = 1
  treat_missing_data  = "notBreaching"


  dimensions = {
    QueueName = aws_sqs_queue.dlq.name
  }

  alarm_actions = [aws_sns_topic.alertas.arn]
}

resource "aws_cloudwatch_log_group" "admin" {
  name              = "/aws/lambda/cine-manage-admin"
  retention_in_days = local.cfg.log_retention_days
  kms_key_id        = aws_kms_key.main.arn
}


output "sqs_compras_url" {
  description = "URL de la Cola de compras en SQS"
  value       = aws_sqs_queue.compras.id
}

output "sqs_errores_dlq_url" {
  description = "URL de la Cola de errores (DLQ) en SQS"
  value       = aws_sqs_queue.dlq.id
}

output "sns_topic_arn" {
  description = "ARN del topico SNS de alertas tecnicas (CloudWatch/DLQ)"
  value       = aws_sns_topic.alertas.arn
}

output "sns_confirmaciones_topic_arn" {
  description = "ARN del topico SNS de confirmaciones de entradas"
  value       = aws_sns_topic.confirmaciones.arn
}

output "cloudfront_url" {
  description = "Dominio publico de CloundFront"
  value       = aws_cloudfront_distribution.cine_cdn.domain_name
}

output "aws_route53_zone_id" {
  description = "ID de la zona alojada en Route53"
  value       = aws_route53_zone.main.zone_id
}

output "acm_certificate_arn" {
  description = "ARN del certificado SSL en ACM"
  value       = aws_acm_certificate.cert.arn
}

output "active_environment" {
  description = "Entorno activo y su configuracion aplicada"
  value = {
    environment = var.environment
    config      = local.cfg
  }
}