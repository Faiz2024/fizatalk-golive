# Agen Optimasi Re-engagement Mingguan

## Hasil yang dibangun
- Setiap Senin pukul 08:00 WIB, database menghitung jumlah kirim, klik, pengguna unik, dan CTR tiap template selama 7 hari penuh.
- Dua template dengan konversi tertinggi dipertahankan. AI membuat dua penantang baru berupa teks dan gambar, tanpa mengubah template aktif.
- Admin menerima satu pesan tinjauan di chat CS yang disematkan, berisi peringkat performa, pratinjau gambar/teks, serta tombol Setujui atau Tolak.
- Setelah disetujui, dua penantang menggantikan dua template terlemah dan pengiriman drip langsung memakai materi baru melalui `file_id` Telegram.
- Penolakan mempertahankan seluruh template lama. Kegagalan AI tidak mengubah rotasi aktif dan tidak memicu percobaan ulang otomatis yang berisiko menggandakan biaya.

## Perubahan teknis
- Tambah tabel kampanye/draf dan pencatatan template pada setiap hasil pengiriman, agar CTR minggu berikutnya dihitung dari jumlah kirim aktual per jenis.
- Tambah RPC atomik untuk klaim jadwal, evaluasi, persetujuan/penolakan, aktivasi draf, dan penyimpanan pesan admin; akses hanya melalui service role.
- Tambah Edge Function `reengagement-agent` untuk AI teks/gambar, unggah gambar ke Telegram, penyimpanan `file_id`, serta notifikasi dan penyematan pesan admin.
- Perluas callback bot khusus admin untuk menyetujui atau menolak draf, dengan validasi identitas admin di server.
- Sesuaikan loader template drip agar membaca materi aktif dari database dengan fallback aman ke empat template saat ini.
- Daftarkan satu pekerjaan mingguan melalui pg_cron/pg_net menuju fungsi baru.

## Verifikasi
- Tambah tes untuk pemilihan dua juara, CTR berbasis kirim aktual, larangan aktivasi tanpa admin, dan otorisasi callback.
- Jalankan seluruh tes Deno terkait, deploy fungsi, lalu uji siklus nyata: evaluasi → draf AI → pesan tersemat → persetujuan admin → materi aktif.
