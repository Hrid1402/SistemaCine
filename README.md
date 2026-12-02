# CinemaSpot - Sistema de Gestión de Cine

CinemaSpot es un sistema de gestión de cine que permite consultar la cartelera, reservar asientos, procesar pagos simulados y administrar películas, salas y funciones.

El backend está desarrollado en Python y utiliza servicios de AWS bajo una arquitectura serverless. La infraestructura se gestiona mediante Terraform y el despliegue se automatiza con GitHub Actions.

## Funcionalidades

### Cliente

- Consulta de cartelera y precios.
- Visualización de disponibilidad de asientos.
- Registro y autenticación de usuarios.
- Reserva de asientos.
- Procesamiento de pagos simulados.
- Consulta del estado de las reservas.

### Administrador

- Registro de películas.
- Creación de salas.
- Programación de funciones.
- Validación de cruces de horarios.
- Control de acceso mediante roles.

## Arquitectura AWS

Los servicios de AWS utilizados en el proyecto son:

| Servicio | Uso en el proyecto |
| --- | --- |
| AWS Lambda | Ejecución de la lógica de negocio del sistema. |
| Amazon API Gateway | Exposición de los endpoints de la API. |
| Amazon Cognito | Autenticación y autorización de usuarios. |
| Amazon RDS (PostgreSQL) | Almacenamiento de películas, salas, funciones y pagos. |
| Amazon RDS Proxy | Gestión de conexiones entre Lambda y PostgreSQL. |
| Amazon DynamoDB | Almacenamiento de reservas y control de disponibilidad de asientos. |
| Amazon S3 | Almacenamiento de pósteres y del estado remoto de Terraform. |
| Amazon CloudFront | Distribución de contenido y acceso a la API. |
| Amazon SQS | Procesamiento asíncrono de compras y gestión de mensajes fallidos. |
| Amazon SNS | Publicación de notificaciones de compras y alertas. |
| Amazon VPC | Aislamiento de los recursos mediante redes privadas. |
| AWS IAM | Gestión de roles y permisos. |
| AWS KMS | Cifrado de datos y recursos. |
| AWS Secrets Manager | Almacenamiento de credenciales de la base de datos. |
| AWS WAF | Protección frente a solicitudes maliciosas y tráfico excesivo. |
| Amazon Route 53 | Gestión de registros DNS y comprobaciones de disponibilidad. |
| AWS Certificate Manager | Gestión de certificados SSL/TLS. |
| Amazon CloudWatch | Monitoreo de logs, métricas y alarmas. |
| AWS Backup | Gestión de respaldos de RDS y DynamoDB. |

## Estructura del proyecto

```text
SistemaCine/
├── .github/
│   └── workflows/
│       ├── deploy.yml
│       └── github-actions-demo.yml
├── assets/
│   └── posters/
├── backend/
│   ├── functions/
│   │   ├── book_seat.py
│   │   ├── get_billboard.py
│   │   ├── init_db.py
│   │   ├── manage_admin.py
│   │   └── process_payment.py
│   └── layers/
│       └── psycopg2_layer.zip
├── infra/
│   ├── api.tf
│   ├── backup.tf
│   ├── cdn.tf
│   ├── compute.tf
│   ├── database_dynamo.tf
│   ├── database_rds.tf
│   ├── dns.tf
│   ├── iam.tf
│   ├── monitoreo.tf
│   ├── network.tf
│   ├── providers.tf
│   ├── security.tf
│   ├── storage_s3.tf
│   ├── variables.tf
│   ├── backend.hcl.example
│   └── terraform.tfvars.example
├── .gitignore
└── README.md
```

- `backend/`: funciones Lambda y dependencias del sistema.
- `infra/`: configuración de los recursos AWS mediante Terraform.
- `assets/`: imágenes y pósteres de las películas.
- `.github/workflows/`: configuración del despliegue automatizado.

## Configuración y despliegue

### Requisitos

- Cuenta de AWS.
- AWS CLI.
- Terraform 1.10 o superior.
- Git.
- Credenciales AWS con los permisos necesarios.
- Bucket S3 para el estado remoto de Terraform.

### 1. Clonar el repositorio

```bash
git clone https://github.com/Hrid1402/SistemaCine.git
cd SistemaCine/infra
```

### 2. Configurar las credenciales de AWS

```bash
aws configure
```

Verificar las credenciales:

```bash
aws sts get-caller-identity
```

### 3. Configurar las variables de Terraform

Crear los archivos `backend.hcl` y `terraform.tfvars` a partir de los archivos de ejemplo.

En PowerShell:

```powershell
Copy-Item backend.hcl.example backend.hcl
Copy-Item terraform.tfvars.example terraform.tfvars
```

Configurar el bucket de estado remoto, las regiones y las variables correspondientes al entorno.

Las credenciales y contraseñas no deben almacenarse directamente en el repositorio.

### 4. Inicializar Terraform

```bash
terraform init -backend-config=backend.hcl
```

### 5. Validar la configuración

```bash
terraform validate
```

### 6. Generar el plan de ejecución

```bash
terraform plan -out=tfplan
```

### 7. Desplegar la infraestructura

```bash
terraform apply tfplan
```

### 8. Consultar los recursos generados

```bash
terraform output
```

Para eliminar la infraestructura:

```bash
terraform destroy
```

Tener en cuenta que este comando puede eliminar recursos y datos almacenados en AWS.

## API

### Endpoints

| Método | Endpoint | Descripción | Acceso |
| --- | --- | --- | --- |
| GET | `/cartelera` | Consulta de películas y disponibilidad de asientos. | Público |
| POST | `/reservar` | Reserva de un asiento. | Autenticado |
| POST | `/pagar` | Procesamiento del pago simulado. | Autenticado |
| POST | `/admin` | Administración de salas, películas y funciones. | Administrador |

### Autenticación

La autenticación se realiza mediante Amazon Cognito. Los endpoints protegidos requieren un token JWT válido.

Las operaciones administrativas están restringidas a los usuarios pertenecientes al grupo `Admins`.

## Base de datos

El sistema utiliza PostgreSQL y DynamoDB para el almacenamiento de información.

### PostgreSQL

| Tabla | Descripción |
| --- | --- |
| `movies` | Información de la cartelera. |
| `rooms` | Información de las salas. |
| `movies_catalog` | Catálogo de películas. |
| `showtimes` | Programación de funciones. |
| `payments` | Registro de pagos. |

### DynamoDB

Se utiliza para gestionar las reservas y el estado de los asientos.

La tabla utiliza las siguientes claves:

- Partition key: `showtime_id`.
- Sort key: `seat_id`.

Los estados de los asientos son:

| Estado | Descripción |
| --- | --- |
| `DISPONIBLE` | Asiento disponible. |
| `PENDING_PAYMENT` | Asiento reservado y pendiente de pago. |
| `PAID` | Asiento con pago confirmado. |

Se utilizan escrituras condicionales para evitar reservas duplicadas de un mismo asiento.

## CI/CD

El despliegue de la infraestructura se automatiza mediante GitHub Actions.

El workflow principal se encuentra en:

```text
.github/workflows/deploy.yml
```

El pipeline se ejecuta al realizar un push a la rama `development`.

```mermaid
flowchart LR
    A[Push a development] --> B[Checkout]
    B --> C[Autenticación AWS]
    C --> D[Terraform Init]
    D --> E[Terraform Validate]
    E --> F[Terraform Plan]
    F --> G[Terraform Apply]
```

La conexión con AWS se realiza mediante OIDC, evitando el uso de credenciales permanentes en GitHub.

Para el funcionamiento del pipeline se deben configurar las variables del entorno `dev`:

| Variable | Descripción |
| --- | --- |
| `AWS_ROLE_ARN` | ARN del rol IAM utilizado por GitHub Actions. |
| `TF_STATE_BUCKET` | Bucket S3 para el estado de Terraform. |

## Seguridad

- Autenticación mediante Amazon Cognito.
- Control de acceso mediante roles y políticas IAM.
- Cifrado de datos mediante AWS KMS.
- Almacenamiento de credenciales en AWS Secrets Manager.
- Aislamiento de recursos mediante subredes privadas.
- Protección de solicitudes mediante AWS WAF.
- Acceso privado al bucket S3 mediante CloudFront.
- Autenticación de GitHub Actions mediante OIDC.

## Monitoreo

El monitoreo del sistema se realiza mediante Amazon CloudWatch.

- Registro de logs de las funciones Lambda.
- Dashboard de invocaciones y errores.
- Alarmas de errores en las funciones Lambda.
- Alarmas de mensajes en la Dead Letter Queue (DLQ).
- Publicación de alertas mediante Amazon SNS.
- Retención de logs durante 365 días.

## Respaldos

AWS Backup se utiliza para realizar copias de seguridad de RDS y DynamoDB.

| Configuración | Valor |
| --- | --- |
| Respaldo diario | 05:00 UTC |
| Respaldo semanal | Domingo, 06:00 UTC |
| Retención | 30 días |
| Región principal | sa-east-1 |
| Región secundaria | us-east-1 |

También se cuenta con recuperación a un punto en el tiempo (PITR) en DynamoDB y versionado de objetos en S3.

## Mejoras pendientes

- Desarrollo de una interfaz web.
- Integración de una pasarela de pagos real.
- Integración del catálogo administrativo con la cartelera.
- Liberación automática de reservas pendientes de pago.
- Optimización de costos de infraestructura.
- Mejoras en las políticas de seguridad.
- Finalización de la configuración del dominio personalizado con Route 53, ACM y CloudFront.