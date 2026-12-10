variable "aws_profile" {
  type    = string
  default = null
}

variable "aws_region" {
  type    = string
  default = "sa-east-1"
}

variable "aws_backup_region" {
  type    = string
  default = "us-east-1"
}

variable "project_name" {
  type    = string
  default = "cinespot-pmv"
}

variable "s3_bucket_name" {
  type    = string
  default = "cinespot-pmv-s3"
}

variable "db_username" {
  type    = string
  default = "cinespot_admin"
}

variable "db_password" {
  type      = string
  sensitive = true
  default   = "CineSpotTemporal2026!"
}

variable "environment" {
  type        = string
  description = "Entorno de despliegue (dev, qa, prod)"
  default     = "dev"

  validation {
    condition     = contains(["dev", "qa", "prod"], var.environment)
    error_message = "El entorno debe ser 'dev', 'qa' o 'prod'."
  }
}

locals {
  env_config = {
    dev = {
      rds_multi_az         = false
      rds_backup_retention = 1
      dynamo_pitr          = false
      enable_dr_backup     = false
      log_retention_days   = 7
      cf_default_ttl       = 0
      cf_max_ttl           = 0
      waf_rate_limit       = 10000
      api_throttling_burst = 200
      api_throttling_rate  = 400
    }
    qa = {
      rds_multi_az         = false
      rds_backup_retention = 3
      dynamo_pitr          = true
      enable_dr_backup     = false
      log_retention_days   = 30
      cf_default_ttl       = 60
      cf_max_ttl           = 300
      waf_rate_limit       = 5000
      api_throttling_burst = 1000
      api_throttling_rate  = 2000
    }
    prod = {
      rds_multi_az         = true
      rds_backup_retention = 7
      dynamo_pitr          = true
      enable_dr_backup     = true
      log_retention_days   = 365
      cf_default_ttl       = 300
      cf_max_ttl           = 3600
      waf_rate_limit       = 2000
      api_throttling_burst = 6000
      api_throttling_rate  = 12000
    }
  }
  cfg = local.env_config[var.environment]
}

variable "domain_name" {
  type        = string
  description = "Dominio principal"
  default     = "cinemaspot.hserver.uk"
}

variable "cloudflare_zone_id" {
  type        = string
  description = "Zone ID de Cloudflare para delegar los NS de Route 53 (dejar vacio para omitir)"
  default     = ""
}