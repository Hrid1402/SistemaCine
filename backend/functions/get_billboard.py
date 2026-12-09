import os
import time
import hashlib
import boto3
import json
import psycopg2
from boto3.dynamodb.conditions import Key
from botocore.client import Config

dynamodb = boto3.resource('dynamodb')

# Caché de respaldo en caso de caída (showtime_id, title, poster_key, price, room, total_seats, total_rows, total_columns)
FALLBACK_MOVIES = [
    (1, 'Oppenheimer', 'posters/poster_oppenheimer.jpg', 15.00, 'Sala 1 - 2D', 300, 15, 20),
    (2, 'La Red Social', 'posters/poster_la_red_social.png', 12.50, 'Sala 2 - 2D', 300, 15, 20)
]

def lambda_handler(event, context):
    try:
        secret_name = os.environ['DB_SECRET_NAME']
        bucket_name = os.environ['S3_BUCKET_NAME']
        region_name = os.environ['AWS_REGION']
        table_name = os.environ['DYNAMODB_TABLE_NAME']
        cloudfront_domain = os.environ.get('CLOUDFRONT_DOMAIN')

        path_params = event.get('pathParameters') or {}
        target_showtime_id = path_params.get('showtime_id')

        query_params = event.get('queryStringParameters') or {}
        try:
            limit = max(1, min(int(query_params.get('limit', 20)), 50))
            offset = max(0, int(query_params.get('offset', 0)))
        except (TypeError, ValueError):
            limit, offset = 20, 0

        rows = None
        try:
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
            if target_showtime_id:
                cursor.execute("""
                    SELECT s.id, m.title, m.poster_key, s.price, r.name,
                           (r.total_rows * r.total_columns) AS total_seats,
                           r.total_rows, r.total_columns
                    FROM showtimes s
                    JOIN movies_catalog m ON s.movie_id = m.id
                    JOIN rooms r ON s.room_id = r.id
                    WHERE s.id = %s;
                """, (int(target_showtime_id),))
            else:
                cursor.execute("""
                    SELECT s.id, m.title, m.poster_key, s.price, r.name,
                           (r.total_rows * r.total_columns) AS total_seats,
                           r.total_rows, r.total_columns
                    FROM showtimes s
                    JOIN movies_catalog m ON s.movie_id = m.id
                    JOIN rooms r ON s.room_id = r.id
                    ORDER BY s.id
                    LIMIT %s OFFSET %s;
                """, (limit, offset))
            rows = cursor.fetchall()
            cursor.close()
            conn.close()
            if not rows and not target_showtime_id and offset == 0:
                rows = FALLBACK_MOVIES
        except Exception:
            # Fallback automático a caché si RDS no disponible
            if target_showtime_id:
                rows = [m for m in FALLBACK_MOVIES if str(m[0]) == str(target_showtime_id)]
            else:
                rows = FALLBACK_MOVIES[offset:offset + limit]

        if target_showtime_id and not rows:
            return {
                "statusCode": 404,
                "headers": {"Content-Type": "application/json"},
                "body": json.dumps({"error": f"Función '{target_showtime_id}' no encontrada."})
            }

        s3_client = boto3.client(
            's3',
            region_name=region_name,
            endpoint_url=f"https://s3.{region_name}.amazonaws.com",
            config=Config(signature_version='s3v4', s3={'addressing_style': 'virtual'})
        )

        table = dynamodb.Table(table_name)
        movies = []
        now = int(time.time())

        for r in rows:
            showtime_id_str = str(r[0])
            items = []
            query_kwargs = {'KeyConditionExpression': Key('showtime_id').eq(showtime_id_str)}
            while True:
                resp = table.query(**query_kwargs)
                items.extend(resp.get('Items', []))
                if 'LastEvaluatedKey' not in resp:
                    break
                query_kwargs['ExclusiveStartKey'] = resp['LastEvaluatedKey']

            seats_status_map = {}
            for item in items:
                st = item.get('status', 'OCUPADO')
                ttl_val = item.get('ttl')
                if st == 'PENDING_PAYMENT' and ttl_val and int(ttl_val) < now:
                    continue
                f = int(item.get('fila', 0))
                c = int(item.get('columna', 0))
                uid = str(item.get('user_id', ''))
                seats_status_map[(f, c)] = {
                    'status': st,
                    'expires_at': int(ttl_val) if (st == 'PENDING_PAYMENT' and ttl_val) else None,
                    'owner_hash': hashlib.sha256(uid.encode()).hexdigest()[:12] if (st == 'PENDING_PAYMENT' and uid) else None
                }

            total_rows = int(r[6]) if len(r) > 6 and r[6] else 15
            total_cols = int(r[7]) if len(r) > 7 and r[7] else 20
            total_seats = int(r[5]) if r[5] else (total_rows * total_cols)
            occupied_count = len(seats_status_map)
            available_seats = max(0, total_seats - occupied_count)
            is_full = available_seats == 0

            if cloudfront_domain:
                poster_url = f"https://{cloudfront_domain}/{r[2]}"
            else:
                poster_url = s3_client.generate_presigned_url(
                    'get_object',
                    Params={'Bucket': bucket_name, 'Key': r[2]},
                    ExpiresIn=3600
                )

            movie_payload = {
                "showtime_id": showtime_id_str,
                "title": r[1],
                "room": r[4],
                "price": float(r[3]),
                "total_seats": total_seats,
                "available_seats": available_seats,
                "is_full": is_full,
                "poster_url": poster_url
            }

            if target_showtime_id:
                room_matrix = []
                for r_idx in range(1, total_rows + 1):
                    row_seats = []
                    row_letter = chr(64 + r_idx)
                    for c_idx in range(1, total_cols + 1):
                        seat_info = seats_status_map.get((r_idx, c_idx))
                        status = seat_info['status'] if seat_info else "DISPONIBLE"

                        seat_obj = {
                            "fila": r_idx,
                            "columna": c_idx,
                            "nombre": f"{row_letter}-{c_idx}",
                            "estado": status
                        }
                        if seat_info and seat_info['expires_at']:
                            seat_obj["expires_at"] = seat_info['expires_at']
                        if seat_info and seat_info.get('owner_hash'):
                            seat_obj["owner_hash"] = seat_info['owner_hash']

                        row_seats.append(seat_obj)
                    room_matrix.append(row_seats)
                movie_payload["room_layout"] = f"Matriz {total_rows}x{total_cols} (Filas 1-{total_rows}, Columnas 1-{total_cols})"
                movie_payload["room_matrix"] = room_matrix

            movies.append(movie_payload)

        return {
            "statusCode": 200,
            "headers": {"Content-Type": "application/json"},
            "body": json.dumps(movies[0] if target_showtime_id else movies)
        }
    except Exception as e:
        return {
            "statusCode": 500,
            "headers": {"Content-Type": "application/json"},
            "body": json.dumps({"error": f"Error en cartelera: {str(e)}"})
        }