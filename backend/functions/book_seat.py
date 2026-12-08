import os
import boto3
import json
import psycopg2
from decimal import Decimal
from botocore.exceptions import ClientError

dynamodb = boto3.resource('dynamodb')
table = dynamodb.Table(os.environ['DYNAMODB_TABLE_NAME'])
sqs_client = boto3.client('sqs')

FALLBACK_CATALOG = {
    "1": {"title": "Oppenheimer", "price": 15.00, "room": "Sala 1 - 2D", "total_rows": 15, "total_columns": 20},
    "2": {"title": "La Red Social", "price": 12.50, "room": "Sala 2 - 2D", "total_rows": 15, "total_columns": 20}
}

def get_showtime_from_db(showtime_id):
    """Consulta la función, película, sala y precio real desde PostgreSQL (RDS)."""
    secret_name = os.environ.get('DB_SECRET_NAME')
    region_name = os.environ.get('AWS_REGION')
    if not secret_name or not region_name:
        return None, False

    client = boto3.client('secretsmanager', region_name=region_name)
    secret = json.loads(client.get_secret_value(SecretId=secret_name)['SecretString'])

    conn = psycopg2.connect(
        host=secret['host'],
        database=secret['dbname'],
        user=secret['username'],
        password=secret['password'],
        port=secret.get('port', 5432),
        connect_timeout=3
    )
    cursor = conn.cursor()
    cursor.execute("""
        SELECT m.title, s.price, r.name, r.total_rows, r.total_columns
        FROM showtimes s
        JOIN movies_catalog m ON s.movie_id = m.id
        JOIN rooms r ON s.room_id = r.id
        WHERE s.id = %s;
    """, (int(showtime_id),))
    row = cursor.fetchone()
    cursor.close()
    conn.close()

    if not row:
        return None, True

    return {
        "title": row[0],
        "price": float(row[1]),
        "room": row[2],
        "total_rows": int(row[3]),
        "total_columns": int(row[4])
    }, True

def parse_and_validate_seat_matrix(body, max_rows=15, max_cols=20):
    try:
        fila = int(body.get('fila'))
        columna = int(body.get('columna'))
    except (TypeError, ValueError):
        return None, None, None, "Los campos 'fila' y 'columna' son obligatorios y deben ser numéricos."

    if fila < 1 or fila > max_rows:
        return None, None, None, f"Fila '{fila}' fuera de rango. Las filas disponibles van del 1 al {max_rows}."
    if columna < 1 or columna > max_cols:
        return None, None, None, f"Columna '{columna}' fuera de rango. Las columnas van del 1 al {max_cols}."

    row_letter = chr(64 + fila)
    seat_id = f"{row_letter}-{columna}"
    return fila, columna, seat_id, None

def lambda_handler(event, context):
    try:
        claims = event.get('requestContext', {}).get('authorizer', {}).get('jwt', {}).get('claims', {})
        user_id = claims.get('email') or claims.get('username') or claims.get('sub')

        body = json.loads(event.get('body', '{}')) if isinstance(event.get('body'), str) else (event.get('body') or {})

        if not user_id:
            user_id = body.get('user_id', 'guest_user')

        showtime_id = body.get('showtime_id') or body.get('show_id')
        if not showtime_id:
            return {
                "statusCode": 400,
                "headers": {"Content-Type": "application/json"},
                "body": json.dumps({"error": "Falta el parámetro showtime_id en la solicitud."})
            }

        try:
            movie_info, db_available = get_showtime_from_db(showtime_id)
        except Exception:
            movie_info, db_available = None, False

        if db_available and not movie_info:
            return {
                "statusCode": 404,
                "headers": {"Content-Type": "application/json"},
                "body": json.dumps({"error": f"La función con showtime_id '{showtime_id}' no existe."})
            }

        if not movie_info:
            movie_info = FALLBACK_CATALOG.get(str(showtime_id))
            if not movie_info:
                return {
                    "statusCode": 404,
                    "headers": {"Content-Type": "application/json"},
                    "body": json.dumps({"error": f"La función con showtime_id '{showtime_id}' no está disponible."})
                }

        fila, columna, seat_id, seat_error = parse_and_validate_seat_matrix(
            body,
            max_rows=movie_info.get("total_rows", 15),
            max_cols=movie_info.get("total_columns", 20)
        )
        if seat_error:
            return {
                "statusCode": 400,
                "headers": {"Content-Type": "application/json"},
                "body": json.dumps({"error": seat_error})
            }

        title = movie_info["title"]
        price = movie_info["price"]
        room = movie_info["room"]

        # Bloqueo atómico del asiento en DynamoDB
        seat_key = f"{showtime_id}#F{fila}C{columna}"
        try:
            table.put_item(
                Item={
                    'showtime_id': str(showtime_id),
                    'seat_id': str(seat_id),
                    'fila': Decimal(str(fila)),
                    'columna': Decimal(str(columna)),
                    'show_id': str(showtime_id),
                    'seat_key': seat_key,
                    'user_id': user_id,
                    'movie_title': title,
                    'amount': Decimal(str(price)),
                    'status': 'PENDING_PAYMENT'
                },
                ConditionExpression='attribute_not_exists(showtime_id) AND attribute_not_exists(seat_id)'
            )
        except ClientError as e:
            if e.response['Error']['Code'] == 'ConditionalCheckFailedException':
                return {
                    "statusCode": 409,
                    "headers": {"Content-Type": "application/json"},
                    "body": json.dumps({"error": f"El asiento en la fila {fila}, columna {columna} ({seat_id}) ya se encuentra reservado."})
                }
            raise e

        # Enviar pedido a la Cola de compras en SQS si el cliente incluye idempotency_key
        sqs_queue_url = os.environ.get('SQS_QUEUE_URL')
        if sqs_queue_url and body.get('idempotency_key'):
            sqs_client.send_message(
                QueueUrl=sqs_queue_url,
                MessageBody=json.dumps({
                    "showtime_id": str(showtime_id),
                    "seat_id": str(seat_id),
                    "user_id": user_id,
                    "idempotency_key": body.get('idempotency_key')
                })
            )

        return {
            "statusCode": 201,
            "headers": {"Content-Type": "application/json"},
            "body": json.dumps({
                "message": f"Asiento {seat_id} reservado con éxito.",
                "showtime_id": str(showtime_id),
                "seat": {
                    "fila": fila,
                    "columna": columna,
                    "nombre": seat_id,
                    "estado": "PENDING_PAYMENT"
                },
                "movie": title,
                "room": room,
                "amount_to_pay": float(price),
                "user": user_id,
                "status": "PENDING_PAYMENT"
            }, default=str)
        }
    except Exception as e:
        return {
            "statusCode": 500,
            "headers": {"Content-Type": "application/json"},
            "body": json.dumps({"error": f"Error reservando asiento: {str(e)}"})
        }