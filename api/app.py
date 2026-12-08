"""API SiLapor! (Flask) - port 8080.

Env: DB_HOST, DB_USER, DB_PASSWORD, DB_NAME, BUCKET_UPLOAD
Kredensial AWS diambil otomatis dari task role (LabRole).
"""
import os
import threading
import uuid

import boto3
import pymysql
from flask import Flask, jsonify, request

app = Flask(__name__)
app.config["MAX_CONTENT_LENGTH"] = 5 * 1024 * 1024  # 5 MB

DB_HOST = os.environ.get("DB_HOST", "")
DB_USER = os.environ.get("DB_USER", "admin")
DB_PASSWORD = os.environ.get("DB_PASSWORD", "")
DB_NAME = os.environ.get("DB_NAME", "silapor")
BUCKET_UPLOAD = os.environ.get("BUCKET_UPLOAD", "")
ALLOWED_EXT = {"jpg", "jpeg", "png"}

s3 = boto3.client("s3", region_name="us-east-1")
_schema_ready = False
_lock = threading.Lock()

SCHEMA = """
CREATE TABLE IF NOT EXISTS laporan (
  id INT AUTO_INCREMENT PRIMARY KEY,
  nama VARCHAR(100) NOT NULL,
  judul VARCHAR(200) NOT NULL,
  isi TEXT,
  foto_key VARCHAR(255) NULL,
  status VARCHAR(20) NOT NULL DEFAULT 'baru',
  created_at TIMESTAMP NOT NULL DEFAULT CURRENT_TIMESTAMP
)
"""


def get_conn():
    return pymysql.connect(
        host=DB_HOST,
        user=DB_USER,
        password=DB_PASSWORD,
        database=DB_NAME,
        port=3306,
        connect_timeout=5,
        autocommit=True,
        cursorclass=pymysql.cursors.DictCursor,
    )


def ensure_schema():
    global _schema_ready
    if _schema_ready:
        return
    with _lock:
        if _schema_ready:
            return
        conn = get_conn()
        try:
            with conn.cursor() as cur:
                cur.execute(SCHEMA)
            _schema_ready = True
        finally:
            conn.close()


def err(msg, code):
    return jsonify({"error": msg}), code


@app.get("/api/health")
def health():
    try:
        ensure_schema()
        conn = get_conn()
        try:
            with conn.cursor() as cur:
                cur.execute("SELECT 1 AS ok")
                cur.fetchone()
        finally:
            conn.close()
        return jsonify({
            "status": "ok",
            "database": "connected",
            "db_host": DB_HOST,
            "bucket": BUCKET_UPLOAD,
        })
    except Exception as e:  # noqa: BLE001
        return jsonify({"status": "error", "database": "failed", "detail": str(e)[:200]}), 503


@app.get("/api/laporan")
def list_laporan():
    try:
        ensure_schema()
        conn = get_conn()
        try:
            with conn.cursor() as cur:
                cur.execute(
                    "SELECT id, nama, judul, foto_key, status, created_at "
                    "FROM laporan ORDER BY id DESC LIMIT 50"
                )
                rows = cur.fetchall()
        finally:
            conn.close()
        for r in rows:
            r["created_at"] = r["created_at"].isoformat()
        return jsonify({"data": rows})
    except Exception as e:  # noqa: BLE001
        return err("database error: " + str(e)[:150], 503)


@app.get("/api/laporan/<int:lid>")
def get_laporan(lid):
    try:
        ensure_schema()
        conn = get_conn()
        try:
            with conn.cursor() as cur:
                cur.execute("SELECT * FROM laporan WHERE id=%s", (lid,))
                row = cur.fetchone()
        finally:
            conn.close()
        if not row:
            return err("laporan tidak ditemukan", 404)
        row["created_at"] = row["created_at"].isoformat()
        return jsonify(row)
    except Exception as e:  # noqa: BLE001
        return err("database error: " + str(e)[:150], 503)


@app.post("/api/laporan")
def create_laporan():
    data = request.get_json(silent=True) or {}
    nama = (data.get("nama") or "").strip()
    judul = (data.get("judul") or "").strip()
    isi = (data.get("isi") or "").strip()
    if not nama or not judul:
        return err("nama dan judul wajib diisi", 400)
    try:
        ensure_schema()
        conn = get_conn()
        try:
            with conn.cursor() as cur:
                cur.execute(
                    "INSERT INTO laporan (nama, judul, isi) VALUES (%s, %s, %s)",
                    (nama[:100], judul[:200], isi),
                )
                new_id = cur.lastrowid
        finally:
            conn.close()
        return jsonify({"id": new_id, "status": "baru"}), 201
    except Exception as e:  # noqa: BLE001
        return err("database error: " + str(e)[:150], 503)


@app.post("/api/laporan/<int:lid>/foto")
def upload_foto(lid):
    f = request.files.get("foto")
    if not f or not f.filename:
        return err("field 'foto' wajib diisi", 400)
    ext = f.filename.rsplit(".", 1)[-1].lower() if "." in f.filename else ""
    if ext not in ALLOWED_EXT:
        return err("hanya jpg/jpeg/png", 400)
    if not BUCKET_UPLOAD:
        return err("BUCKET_UPLOAD belum dikonfigurasi", 500)
    try:
        ensure_schema()
        conn = get_conn()
        try:
            with conn.cursor() as cur:
                cur.execute("SELECT id FROM laporan WHERE id=%s", (lid,))
                if not cur.fetchone():
                    return err("laporan tidak ditemukan", 404)
                key = "foto/%d-%s.%s" % (lid, uuid.uuid4().hex[:8], ext)
                s3.upload_fileobj(
                    f.stream, BUCKET_UPLOAD, key,
                    ExtraArgs={"ContentType": f.mimetype or "application/octet-stream"},
                )
                cur.execute("UPDATE laporan SET foto_key=%s WHERE id=%s", (key, lid))
        finally:
            conn.close()
        return jsonify({"id": lid, "foto_key": key}), 201
    except Exception as e:  # noqa: BLE001
        return err("gagal unggah: " + str(e)[:150], 500)


if __name__ == "__main__":
    app.run(host="0.0.0.0", port=8080)
