"""Lambda silapor-foto-processor.

Dipicu S3 (prefix foto/). Menyalin foto ke bucket tujuan (DEST_BUCKET)
sebagai processed/<nama-file> dan menulis metadata processed/<nama-file>.json.
"""
import json
import os
import urllib.parse
from datetime import datetime, timezone

import boto3

s3 = boto3.client("s3")
DEST_BUCKET = os.environ["DEST_BUCKET"]
SRC_PREFIX = "foto/"
DEST_PREFIX = "processed/"


def lambda_handler(event, context):
    hasil = []
    for rec in event.get("Records", []):
        src_bucket = rec["s3"]["bucket"]["name"]
        key = urllib.parse.unquote_plus(rec["s3"]["object"]["key"])

        if src_bucket == DEST_BUCKET or not key.startswith(SRC_PREFIX):
            continue  # cegah rekursi / objek di luar prefix

        head = s3.head_object(Bucket=src_bucket, Key=key)
        nama = key[len(SRC_PREFIX):]
        dest_key = DEST_PREFIX + nama

        s3.copy_object(
            Bucket=DEST_BUCKET,
            Key=dest_key,
            CopySource={"Bucket": src_bucket, "Key": key},
        )

        meta = {
            "source_bucket": src_bucket,
            "source_key": key,
            "dest_bucket": DEST_BUCKET,
            "dest_key": dest_key,
            "size_bytes": head["ContentLength"],
            "content_type": head.get("ContentType", "unknown"),
            "processed_at": datetime.now(timezone.utc).isoformat(),
            "status": "processed",
        }
        s3.put_object(
            Bucket=DEST_BUCKET,
            Key=dest_key + ".json",
            Body=json.dumps(meta, indent=2).encode("utf-8"),
            ContentType="application/json",
        )
        print("OK", key, "->", dest_key)
        hasil.append(dest_key)

    return {"processed": hasil}
