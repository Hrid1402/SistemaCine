import os
import boto3
import json
import psycopg2
import time

def lambda_handler(event, context):
    secret_name = os.environ['DB_SECRET_NAME']
    region_name = os.environ['AWS_REGION']

    # Recupera credenciales desde AWS Secrets Manager
    client = boto3.client('secretsmanager', region_name=region_name)
    secret = json.loads(client.get_secret_value(SecretId=secret_name)['SecretString'])

    db_host = os.environ.get('DB_DIRECT_HOST') or secret.get('host')

    conn = None
    for attempt in range(6):
        try:
            print(f"Intento de conexion {attempt + 1}/6 a {db_host}...")
            conn = psycopg2.connect(
                host=db_host,
                database=secret['dbname'],
                user=secret['username'],
                password=secret['password'],
                port=secret.get('port', 5432),
                connect_timeout=5
            )
            print("Conexion establecida con exito.")
            break
        except Exception as e:
            print(f"Intento {attempt + 1} fallo: {e}")
            if attempt == 5:
                raise e
            time.sleep(5)

    cursor = conn.cursor()

    # Crea tablas y asegura columnas para sala, precio y cantidad de asientos
    cursor.execute("""
        CREATE TABLE IF NOT EXISTS movies (
            id SERIAL PRIMARY KEY,
            title VARCHAR(255) NOT NULL,
            poster_key VARCHAR(255) NOT NULL,
            price DECIMAL(10, 2) NOT NULL DEFAULT 15.00,
            room VARCHAR(50) NOT NULL DEFAULT 'Sala 1 - 2D',
            total_seats INT NOT NULL DEFAULT 300
        );

        ALTER TABLE movies ADD COLUMN IF NOT EXISTS price DECIMAL(10, 2) NOT NULL DEFAULT 15.00;
        ALTER TABLE movies ADD COLUMN IF NOT EXISTS room VARCHAR(50) NOT NULL DEFAULT 'Sala 1 - 2D';
        ALTER TABLE movies ADD COLUMN IF NOT EXISTS total_seats INT NOT NULL DEFAULT 300;

        CREATE TABLE IF NOT EXISTS rooms (
            id SERIAL PRIMARY KEY,
            name VARCHAR(100) UNIQUE NOT NULL,
            total_rows INT NOT NULL DEFAULT 15,
            total_columns INT NOT NULL DEFAULT 20
        );

        CREATE TABLE IF NOT EXISTS movies_catalog (
            id SERIAL PRIMARY KEY,
            title VARCHAR(255) NOT NULL,
            poster_key VARCHAR(255) NOT NULL,
            duration_minutes INT NOT NULL DEFAULT 120
        );

        CREATE TABLE IF NOT EXISTS showtimes (
            id SERIAL PRIMARY KEY,
            movie_id INT NOT NULL,
            room_id INT NOT NULL,
            price DECIMAL(10, 2) NOT NULL DEFAULT 15.00,
            start_time TIMESTAMP NOT NULL,
            end_time TIMESTAMP NOT NULL
        );

        CREATE TABLE IF NOT EXISTS payments (
            id SERIAL PRIMARY KEY,
            idempotency_key VARCHAR(255) UNIQUE NOT NULL,
            amount DECIMAL(10, 2) NOT NULL,
            status VARCHAR(50) NOT NULL
        );

        INSERT INTO movies (id, title, poster_key, price, room, total_seats)
        VALUES
            (1, 'Oppenheimer', 'posters/poster_oppenheimer.jpg', 15.00, 'Sala 1 - 2D', 300),
            (2, 'La Red Social', 'posters/poster_la_red_social.png', 12.50, 'Sala 2 - 2D', 300)
        ON CONFLICT (id) DO UPDATE
        SET title = EXCLUDED.title,
            poster_key = EXCLUDED.poster_key,
            price = EXCLUDED.price,
            room = EXCLUDED.room,
            total_seats = EXCLUDED.total_seats;

        INSERT INTO rooms (id, name, total_rows, total_columns)
        VALUES
            (1, 'Sala 1 - 2D', 15, 20),
            (2, 'Sala 2 - 2D', 15, 20)
        ON CONFLICT (id) DO NOTHING;

        INSERT INTO movies_catalog (id, title, poster_key, duration_minutes)
        VALUES
            (1, 'Oppenheimer', 'posters/poster_oppenheimer.jpg', 180),
            (2, 'La Red Social', 'posters/poster_la_red_social.png', 120)
        ON CONFLICT (id) DO NOTHING;

        INSERT INTO showtimes (id, movie_id, room_id, price, start_time, end_time)
        VALUES
            (1, 1, 1, 15.00, '2026-12-01 18:00:00', '2026-12-01 21:15:00'),
            (2, 2, 2, 12.50, '2026-12-01 19:00:00', '2026-12-01 21:15:00')
        ON CONFLICT (id) DO NOTHING;

        SELECT setval(pg_get_serial_sequence('rooms', 'id'), COALESCE((SELECT MAX(id) FROM rooms), 1));
        SELECT setval(pg_get_serial_sequence('movies_catalog', 'id'), COALESCE((SELECT MAX(id) FROM movies_catalog), 1));
        SELECT setval(pg_get_serial_sequence('showtimes', 'id'), COALESCE((SELECT MAX(id) FROM showtimes), 1));
    """)
    
    conn.commit()
    cursor.close()
    conn.close()

    return {"statusCode": 200, "body": json.dumps({"message": "Base de datos inicializada correctamente para matriz de 15x20 (300 asientos)."})}