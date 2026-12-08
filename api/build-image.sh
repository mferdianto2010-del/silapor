#!/bin/bash
# Dijalankan PANITIA (CloudShell / mesin ber-Docker, x86_64) untuk membuat silapor-api.tar
set -e
docker build --platform linux/amd64 -t silapor-api:1.0 .
docker save silapor-api:1.0 -o silapor-api.tar
ls -lh silapor-api.tar
