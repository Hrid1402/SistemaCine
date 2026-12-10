# CinemaSpot

Sistema serverless de venta y reserva de entradas de cine desplegado sobre AWS con Terraform.

## Arquitectura

* **Amazon CloudFront + AWS WAFv2**: Distribución CDN con HTTPS, políticas de seguridad en cabeceras, rate limiting y reglas administradas.
* **Amazon Route 53 + ACM + Cloudflare**: Dominio personalizado (`cinemaspot.hserver.uk`), certificado SSL/TLS en `us-east-1` y delegación automática de registros `NS`.
* **Amazon S3**: Almacenamiento privado del frontend estático y pósters (acceso mediante OAC), más buckets dedicados de logs con ciclo de vida a 30 días.
* **Amazon API Gateway (HTTP API)**: Puerta de entrada bajo `/api/*` con throttling por entorno y access logs en CloudWatch.
* **Amazon Cognito**: Registro, autenticación de usuarios, grupo `Admins` y emisión de tokens JWT (60 minutos).
* **AWS Lambda**: Lógica de negocio en Python 3.11 dentro de subredes privadas (sin salida directa a Internet; conexión mediante VPC Endpoints).
* **Amazon DynamoDB**: Control atómico de asientos con TTL de 10 minutos para reservas pendientes de pago y PITR en producción.
* **Amazon RDS (PostgreSQL) + RDS Proxy**: Persistencia relacional cifrada con KMS, Multi-AZ en producción, Enhanced Monitoring, Performance Insights y query logging.
* **Amazon SQS & SNS**: Colas para procesamiento/DLQ y tópicos para alertas operativas y notificaciones.
* **AWS KMS & Secrets Manager**: Cifrado en reposo y almacenamiento de credenciales de base de datos.
* **AWS Backup**: Respaldos programados con copia cross-region a `us-east-1` en producción.
* **Amazon CloudWatch**: Métricas, alarmas, dashboard centralizado, VPC Flow Logs y logs de WAF/Route 53/API Gateway.

## Endpoints de la API

| Método | Ruta | Acceso | Descripción |
| :--- | :--- | :--- | :--- |
| `GET` | `/api/cartelera` | Público | Lista películas, funciones, salas y precios (con paginación). |
| `GET` | `/api/cartelera/{showtime_id}` | Público | Consulta el mapa completo de asientos de una función. |
| `POST` | `/api/reservar` | Protegido (JWT) | Bloquea atómicamente un asiento en DynamoDB con TTL de 10 minutos. |
| `DELETE` | `/api/reservar` | Protegido (JWT) | Libera una reserva pendiente de pago del usuario autenticado. |
| `POST` | `/api/pagar` | Protegido (JWT) | Procesa el pago con idempotencia en PostgreSQL y confirma el asiento. |
| `POST` | `/api/admin` | Protegido (JWT + Grupo `Admins`) | Crea salas, películas (con subida de póster a S3) y funciones. |

> **Autenticación:** Las rutas protegidas usan un **JWT Authorizer** en API Gateway conectado al User Pool de **Amazon Cognito** (`Authorization: Bearer <token>`).

## Entornos (`dev`, `qa` y `prod`)

La infraestructura se parametriza mediante `var.environment` en `infra/variables.tf`:
* **`dev`:** Single-AZ en RDS, retención de backups de 1 día, PITR y backup DR desactivados, retención de logs de 7 días y caché de CloudFront en `0`.
* **`qa`:** Single-AZ en RDS, retención de backups de 3 días, DynamoDB PITR activo, backup DR desactivado, retención de logs de 30 días, caché corta en CloudFront (`60s`/`300s`) y límites intermedios de throttling/WAF.
* **`prod`:** RDS Multi-AZ, retención de backups de 7 días, DynamoDB PITR y backup DR activos, retención de logs de 365 días, caché de CloudFront habilitada y límites de throttling productivos.

## Despliegue

### Requisitos previos
* Copiar `infra/terraform.tfvars.example` a `infra/terraform.tfvars` y completar `cloudflare_zone_id` y credenciales de BD.
* Exportar en la sesión local el token DNS de Cloudflare:
  ```powershell
  $env:CLOUDFLARE_API_TOKEN = "<token>"
  ```

### Comandos (ejecutar dentro de `infra/`)
```powershell
cd infra
terraform init
terraform apply
```