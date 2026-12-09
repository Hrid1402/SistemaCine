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
}

variable "domain_name" {
  type        = string
  description = "Dominio principal"
  default     = "cinemaspot.hserver.uk"
}