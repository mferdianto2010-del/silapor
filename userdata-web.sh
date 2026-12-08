#!/bin/bash
# User data web tier SiLapor! - Amazon Linux 2023
set -xe
dnf install -y httpd

TOKEN=$(curl -s -X PUT "http://169.254.169.254/latest/api/token" -H "X-aws-ec2-metadata-token-ttl-seconds: 300")
IID=$(curl -s -H "X-aws-ec2-metadata-token: $TOKEN" http://169.254.169.254/latest/meta-data/instance-id)
AZ=$(curl -s -H "X-aws-ec2-metadata-token: $TOKEN" http://169.254.169.254/latest/meta-data/placement/availability-zone)

cat > /var/www/html/index.html <<'HTML'
<!DOCTYPE html>
<html lang="id">
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1">
<title>SiLapor! - Portal Pengaduan Warga</title>
<style>
  body{font-family:Arial,sans-serif;background:#f2f5f9;margin:0;color:#1b2430}
  header{background:#0b5cad;color:#fff;padding:20px 24px}
  header h1{margin:0;font-size:24px}
  main{max-width:720px;margin:24px auto;padding:0 16px}
  .card{background:#fff;border-radius:10px;padding:20px;margin-bottom:20px;box-shadow:0 1px 4px rgba(0,0,0,.1)}
  label{display:block;margin:10px 0 4px;font-weight:bold}
  input,textarea{width:100%;padding:8px;box-sizing:border-box;border:1px solid #b9c3d0;border-radius:6px}
  button{margin-top:14px;background:#0b5cad;color:#fff;border:0;padding:10px 18px;border-radius:6px;cursor:pointer}
  .meta{font-size:13px;color:#46566a}
  #hasil{margin-top:12px;font-weight:bold}
  li{margin-bottom:6px}
</style>
</head>
<body>
<header><h1>SiLapor!</h1><div>Portal pengaduan dan aspirasi warga</div></header>
<main>
  <div class="card meta">
    Dilayani oleh <b>Instance ID: __IID__</b> &middot; <b>AZ: __AZ__</b>
  </div>
  <div class="card">
    <h2>Kirim Laporan</h2>
    <label for="nama">Nama</label><input id="nama">
    <label for="judul">Judul laporan</label><input id="judul">
    <label for="isi">Isi laporan</label><textarea id="isi" rows="4"></textarea>
    <label for="foto">Foto bukti (jpg/png)</label><input id="foto" type="file" accept=".jpg,.jpeg,.png">
    <button onclick="kirim()">Kirim</button>
    <div id="hasil"></div>
  </div>
  <div class="card">
    <h2>Laporan Terbaru</h2>
    <ul id="daftar"><li>Memuat...</li></ul>
  </div>
</main>
<script>
async function kirim(){
  const out = document.getElementById('hasil');
  out.textContent = 'Mengirim...';
  try{
    const r = await fetch('/api/laporan',{method:'POST',headers:{'Content-Type':'application/json'},
      body:JSON.stringify({nama:nama.value,judul:judul.value,isi:isi.value})});
    const d = await r.json();
    if(!r.ok){ out.textContent = 'Gagal: '+(d.error||r.status); return; }
    let pesan = 'Laporan terkirim, nomor #'+d.id;
    if(foto.files.length){
      const fd = new FormData(); fd.append('foto', foto.files[0]);
      const r2 = await fetch('/api/laporan/'+d.id+'/foto',{method:'POST',body:fd});
      const d2 = await r2.json();
      pesan += r2.ok ? ' (foto terunggah)' : ' (foto gagal: '+(d2.error||r2.status)+')';
    }
    out.textContent = pesan;
    muat();
  }catch(e){ out.textContent = 'Error jaringan: '+e; }
}
async function muat(){
  const ul = document.getElementById('daftar');
  try{
    const r = await fetch('/api/laporan'); const d = await r.json();
    ul.innerHTML = '';
    (d.data||[]).forEach(x=>{
      const li = document.createElement('li');
      li.textContent = '#'+x.id+' '+x.judul+' - '+x.nama+(x.foto_key?' [foto]':'');
      ul.appendChild(li);
    });
    if(!ul.children.length) ul.innerHTML = '<li>Belum ada laporan.</li>';
  }catch(e){ ul.innerHTML = '<li>API belum tersedia.</li>'; }
}
muat();
</script>
</body>
</html>
HTML

sed -i "s/__IID__/${IID}/; s/__AZ__/${AZ}/" /var/www/html/index.html
echo "ok" > /var/www/html/health
systemctl enable --now httpd
