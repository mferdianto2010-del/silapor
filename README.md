# Paket Kode Simulasi LKS Cloud Computing - SiLapor!

## Untuk PESERTA (dibagikan panitia)
- userdata-web.sh                 -> Launch Template (Modul D)
- task-definition.template.json   -> acuan Task Definition (Modul E)
- lambda_function.py              -> fungsi Lambda (Modul F)
- s3-put-event.json               -> event uji Lambda (ganti KODE)
- silapor-api.tar                 -> image API (dihasilkan panitia dari folder api/)

## Untuk PANITIA / JURI
- api/                 -> sumber API Flask + Dockerfile. Buat image dengan:
                          cd api && ./build-image.sh   (di CloudShell / mesin ber-Docker x86_64)
- verifikasi.sh        -> pemeriksaan otomatis: ./verifikasi.sh <kode-peserta>

Uji lokal yang sudah dijalankan: logika Lambda dan endpoint API (dengan DB/S3 tiruan),
sintaks bash, dan validitas JSON. Belum diuji langsung di akun Learner Lab, jadi
lakukan satu kali uji coba penuh sebelum hari lomba.
