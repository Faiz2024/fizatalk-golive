# Roadmap

## Jeda re-engagement +3, +5, +8 hari (7 Des 2026)
- [x] Terapkan pengingat pertama setelah 3 hari, kedua setelah 5 hari, dan berikutnya setiap 8 hari melalui RPC atomik.
- [x] Rata-rata bergerak 5/8 hari membekukan target harian; total diskalakan maksimal 11.400/hari, batas 40/20 dan prioritas pengguna 3–4 hari tetap berlaku.
- [x] Lima pengujian SQL transaksional dan tiga tes pengirim lulus; target transisi aktif 7.710 (2.116 hangat + 5.594 lanjutan), pengiriman produksi berjalan, dan 0 akun uji tersisa.

## Survei sumber pengguna baru (6 Des 2026)
- [x] Terapkan lima pilihan sumber hanya untuk pengguna baru, simpan sekali via RPC, lalu ubah pesan ke persetujuan dan Cari Partner tanpa menyebut Premium.
- [x] 13 tes Deno lulus termasuk alur /start → sumber → persetujuan → pencarian; tes SQL pengguna lama/baru, lima sumber, klik ulang, validasi dan referal lulus, 0 akun uji tersisa; migrasi serta telegram-webhook Supabase diterapkan.
- [ ] Verifikasi alur Telegram produksi melalui Railway — memerlukan penerapan Railway dari kode terbaru dan interaksi akun Telegram.

## Onboarding ringan (5 Des 2026)
- [x] Tampilkan persetujuan TOS ringkas, usia 18+, dan tombol Cari Partner di awal.
- [x] Tunda pengisian gender/lokasi hingga 24 jam setelah pendaftaran; samakan /start, pencarian, dan tombol lama tanpa menghentikan chat.
- [x] 14 tes Deno perilaku lulus dengan runtime --no-check Railway; tes SQL batas 24 jam, pencarian tanpa profil, lokasi dan sanksi lulus, 0 pengguna uji tersisa; migrasi serta telegram-webhook Supabase diterapkan.
- [ ] Verifikasi penerapan handler Railway dan alur Telegram nyata — memerlukan redeploy Railway dari kode terbaru; tidak ada akses penerapan Railway dalam alat saat ini.

## Batas aman dan cakupan re-engagement (3 Des 2026)
- [x] Periksa kapasitas: agregat hari ini 46.637 eligible; target rotasi terverifikasi 3.928 (1.193 hangat + 2.735 dingin), berbeda dari seluruh eligible.
- [x] Aktifkan kebijakan aman 40 penerima siang/20 pada 19–22 WIB dan anggaran 75 detik, selaras dengan RPC dan jadwal.
- [x] Pengguna memilih jatah harian rotasi; jeda 7/14 hari dipertahankan.
- [x] Selaraskan RPC, jadwal dua menit (330 putaran/hari), timeout panggilan 90 detik, retry hari yang sama dan batas pengirim; deploy reengage-users serta verifikasi respons 200 saat jam senyap.
- [x] Bekukan target harian, simpan klaim yang dapat dipulihkan dan checkpoint per 10 hasil; 24 tes Deno dan empat pengujian SQL lulus, termasuk simulasi kapasitas 3.929, batas 21.58 WIB, cooldown, idempotensi, dan retry_after 600 detik; tidak ada data uji tersisa.
- [ ] Verifikasi penerimaan Telegram nyata dan penyelesaian target harian — menunggu 11.00–22.00 WIB; penerimaan tidak dapat dijamin saat Telegram/layanan gagal atau akun memblokir bot.

## Pacing dinamis dan prioritas tiga hari (2 Des 2026)
- [x] Selaraskan agregat eligible menjadi hangat 3–21 hari dan dingin >21 hari, dengan kuota siklus 7/14 hari.
- [x] Dahulukan pengguna genap tiga hari pasif tanpa menunggu kursor; pertahankan blokir, sanksi, dan jeda pengiriman.
- [x] Uji prioritas tepat tiga hari, pengguna kembali, kuota, cooldown, lease dan hasil terlambat melalui dua uji database yang seluruhnya dibatalkan; 18 tes handler/kebijakan lulus.
- [x] Deploy reengage-users dan verifikasi respons HTTP 200 saat jam senyap; target dari agregat saat ini 3.619 pesan/hari, dengan batas aman per putaran.
- [ ] Verifikasi pengiriman Telegram nyata pada jadwal 11.00–22.00 WIB — menunggu jam pengiriman dan penerimaan pesan; tidak mengirim pesan di luar jadwal untuk pengujian.

## Agen optimasi re-engagement mingguan (30 Nov 2026)
- [x] Catat jumlah kirim aktual per template dan evaluasi CTR tujuh hari di database.
- [x] Buat dua teks/gambar penantang dengan AI; dua template terbaik tetap dipertahankan.
- [x] Kirim pratinjau dan pesan persetujuan tersemat ke admin; aktivasi hanya setelah persetujuan.
- [x] Jadwalkan siklus Senin 08.00 WIB, tambahkan penguncian/idempotensi, serta uji alur lengkap; 138 regresi lulus dan siklus produksi ID 75b77c3c disetujui melalui webhook.

## Perbaikan build Railway (27 Nov 2026)
- [x] Tambahkan Dockerfile bot di root dan arahkan railway.json ke Dockerfile tersebut, tanpa mengubah website atau aturan bot.
- [x] Dua tes konfigurasi deploy dan 54 regresi Railway lulus; build preview OK. Build container dan bot produksi belum diverifikasi karena Docker/akses deployment Railway tidak tersedia.
- [ ] Redeploy dan verifikasi bot aktif — memerlukan akses deployment Railway dan interaksi Telegram nyata.

## Ketahanan koneksi bot tahap 1 (27 Nov 2026)
- [x] Naikkan batas panggilan database serentak menjadi 40 dan timeout total menjadi 8 detik, termasuk waktu antre.
- [x] Naikkan ambang circuit breaker menjadi 15 kegagalan/10 detik; hanya HTTP 502/503/504 dihitung, bukan timeout atau pembatalan lokal.
- [x] Jalankan 54 regresi koneksi/Railway, termasuk timeout antrean yang tidak membuka circuit dan permintaan berikutnya berhasil; tanpa mengubah matching, fallback state, maupun broadcast.
- [ ] Aktifkan perubahan melalui redeploy Railway dan verifikasi interaksi Telegram nyata — memerlukan akses deployment Railway dan akun Telegram.

## Agen AI Channel FizaTalk (24 Nov 2026)
- [x] Ikat rangkuman ke pertanyaan channel terbaru yang sudah tayang; ambil maksimal 100 jawaban setelah waktu tayang dan berikan konteks pertanyaan kepada AI.
- [x] Pastikan jawaban pertanyaan lama atau yang sudah masuk draf tidak dihitung ulang; 35 tes lulus, pengujian database mengambil 100+5 jawaban baru tanpa duplikasi, data uji bersih, dan fungsi aktif merespons HTTP 200 tanpa draf baru saat belum ada pertanyaan tayang.
- [x] Tambahkan penyimpanan masukan, draf posting, status persetujuan, serta penguncian pekerjaan melalui RPC atomik.
- [x] Tambahkan `/feedback`, draf harian 09.00 WIB, rangkuman maksimal 100 masukan, dan `/giveaway` dengan tautan dari admin.
- [x] Tambahkan persetujuan, variasi baru, penolakan, pemolesan jawaban admin, dan `/channel_resume` tanpa posting otomatis.
- [x] Integrasikan pekerjaan AI asinkron ke Railway dan Supabase serta jadwal satu kali per hari.
- [x] Uji aturan keamanan, idempotensi, batas pekerjaan, regresi bot, deploy, serta persetujuan admin nyata hingga pesan channel ID 178.
- [x] Hapus kebutuhan kunci rahasia tambahan; jadwal memakai kunci publik Supabase dan tindakan admin memakai kredensial server yang sudah ada.
- [x] Tambahkan tombol Jawab pada posting interaktif dan panduan `/start feedback`; pilihan Ya/Tidak tampil di pratinjau admin dan tersimpan pada draf.
- [x] Tambahkan `/channel_post jawab|polos <teks>` untuk draf admin di luar jadwal, wajib dipoles AI dan disetujui sebelum posting; 40 tes lulus, fungsi aktif merespons, dan tidak ada posting uji ke channel.
- [x] Dahulukan rangkuman sebelum posting otomatis baru, tahan pembuatan/persetujuan sampai rangkuman tayang dan tidak ada jawaban baru tersisa, serta tambahkan `/channel_summary` untuk rangkuman manual admin; 43 regresi dan simulasi database transaksional lulus, fungsi aktif terverifikasi tanpa posting uji.

## Optimasi lanjutan Railway dan Supabase (24 Nov 2026)
- [x] Tahap 1: maksimal 20 panggilan database bersamaan per proses Railway, pembatalan antrean tanpa kebocoran slot, dan timeout total 5 detik.
- [x] Tahap 2: pesan/edited message dibatasi 3 per detik bergulir per pengguna; kelebihan selesai HTTP 200 tanpa database/Telegram API, pembayaran dan tombol dikecualikan.
- [x] Tahap 3: cron re-engagement terverifikasi tetap menuju Railway setiap 2 jam (09.00–21.00 WIB); penghitung eligible enam jam memakai index-only scan dan selesai 230 ms; indeks lama tumpang tindih dihapus.
- [x] Tahap 4: autovacuum `waiting_queue` aktif pada skala 5% dan cost limit 500; statistik tabel diperbarui tanpa mengubah data.
- [x] 113 regresi Railway/bot/pembayaran lulus, termasuk 20 koneksi maksimum, pembatalan antrean, rolling window 3 pesan/detik, dan nol I/O pada pesan keempat.
- [ ] Redeploy Railway untuk membawa pembatas konkurensi dan anti-flood terbaru; lalu uji health dan interaksi Telegram nyata.

## Audit ketahanan database seluruh jalur (24 Nov 2026)
- [x] Pesan `/start`, semua perintah, media, dan relay: dibaca pada `handleTelegramWebhook`/`getMessageContext`; error database kembali 200 dengan pesan sibuk dan tercakup simulasi.
- [x] Semua tombol, laporan kontekstual, moderasi admin, rating, dan tombol voice: callback induk mengubah kegagalan menjadi 200, ACK aksi berat mendahului database; tidak ada retry Telegram.
- [x] Stars pre-checkout/successful-payment: tetap 500 saat database gagal, update lama tidak dibuang, charge tercatat tidak diproses dua kali; error pre-checkout tak terduga kini juga 500 sedangkan payload tidak valid ditolak tanpa database.
- [x] Pakasir/Sakurupiah: kegagalan provider payment tetap dapat dicoba ulang provider, bukan retry webhook Telegram; kontrak dan verifikasi pembayaran tidak diubah.
- [x] Voice exchange: jalur service-to-service bertanda tangan memakai client bersama dan mengembalikan `database_error` ke bot voice; bukan webhook Telegram sehingga tidak memicu badai retry Telegram.
- [x] Re-engagement serta cron re-engagement, eligible count, snapshot harian, dan penalty decay: kode penjadwal/handler dibaca; memakai RPC/client bersama dan tidak melewati retry webhook Telegram.
- [x] Statistik admin dan `/stats`: satu pembacaan cache, RPC beradvisory lock/fallback, HTTP 200 saat data tidak tersedia; tidak memindai pengguna dari webhook.
- [x] Jembatan database admin: kini memakai timeout 5 detik, circuit breaker, dan singleton yang sama; dashboard tetap memakai batas 12 detik khusus dengan fallback.
- [x] Setup webhook Railway dan Supabase: keduanya kini memakai helper URL Railway yang sama; pintu lama tidak dapat lagi mengalihkan produksi ke `functions.supabase.co`.
- [x] Health, monitor antrean, dan graceful shutdown: health tidak menyentuh database, alert hanya di atas 300 dengan cooldown, dan seluruh tes lulus.
- [x] Perbaikan tidak mengubah transaksi selesai, izin, pengaturan produk, maupun data contoh.
- [x] 109 regresi lulus (99 webhook/bot + 10 Pakasir), task Railway 16 lulus, pemeriksaan tipe file yang diubah lulus.
- [ ] Verifikasi eksekusi RPC dan respons Telegram nyata setelah database Healthy; redeploy Railway diperlukan untuk membawa perbaikan handler terbaru.

## Penanganan timeout statistik preview (24 Nov 2026)
- [x] Reproduksi HTTP 500 `TimeoutError` pada `admin-stats`; dashboard menampilkan pesan gagal tetapi respons resource memicu error preview.
- [x] Ubah timeout menjadi payload `STATS_UNAVAILABLE` HTTP 200, deploy `admin-stats`, lalu verifikasi dashboard tetap tampil tanpa error resource.

## Mitigasi badai retry Telegram (24 Nov 2026)
- [x] Buang pesan/chat yang tertahan lebih dari 90 detik tanpa menyentuh database; pembayaran Stars dan callback tetap diproses.
- [x] Terapkan circuit breaker 5 kegagalan/10 detik dengan jeda pemulihan 10 detik pada koneksi PostgREST bersama.
- [x] Hentikan retry Telegram untuk interaksi biasa yang gagal, beri pesan coba lagi, dan pertahankan retry untuk pembayaran Stars; charge yang sudah tercatat tidak diproses dua kali.
- [x] Alihkan `/stats` admin ke satu pembacaan cache dashboard dan pertahankan dashboard tanpa retry otomatis.
- [x] Pantau `pending_update_count` tiap 10 menit dan beri tahu admin bila melewati 300, dengan peringatan maksimal sekali per 30 menit.
- [x] Jalankan 106 regresi, simulasi webhook tanpa database/saat database gagal, pemeriksaan build, dan validasi diff.
- [x] Deploy Railway berhasil dan health publik kembali HTTP 200 pada 24 Nov 2026.
- [x] Reproduksi `/start` melalui Railway: webhook resmi benar, autentikasi sah, uji HTTP 200; pesan “koneksi sedang sibuk” berasal dari kegagalan database, bukan token atau webhook.
- [x] Uji PostgREST dan RPC ringan berulang selama lebih dari dua menit; keduanya timeout dan pemeriksaan internal melaporkan pooler unavailable/proyek kemungkinan paused atau waking.
- [ ] Pulihkan proyek Supabase `gqjbogkpzsuxscsxoxpe` yang dikonfirmasi pengguna berstatus **Unhealthy** melalui Restart project/database di dashboard — memerlukan akses pemilik; setelah Healthy/Active, uji `/start` dan RPC kembali.
- [ ] Verifikasi RPC statistik pada database aktif — pooler yang dapat diakses Lovable masih unavailable.

## Pemulihan statistik admin (23 Nov 2026)
- [x] Tambahkan cache dan penguncian anti-tumpang-tindih pada RPC dashboard serta referal; hasil terakhir menjadi fallback saat refresh sibuk atau gagal.
- [x] Batasi fetch statistik admin 12 detik dan hentikan retry otomatis dashboard yang dapat menggandakan beban database.
- [ ] Uji RPC normal/bersamaan, periksa preview dashboard, jalankan regresi, dan simpan perubahan.

## Pemulihan timeout webhook (23 Nov 2026)
- [x] Kuras 3.582 update tertahan dan turunkan webhook aktif dari 100 menjadi 40 koneksi; antrean kembali 0 dan error Telegram terakhir hilang.
- [x] Tambahkan batas tunggu database 5 detik dengan penerusan pembatalan pada service client bersama.
- [x] Jalankan 92 regresi, verifikasi webhook tetap 40 tanpa error Telegram, dan simpan perubahan runtime.

## Optimasi runtime Railway (22 Nov 2026)
- [x] Satukan service client per proses agar koneksi HTTP keep-alive digunakan ulang oleh seluruh handler aktif.
- [x] Tambahkan cache RAM ber-TTL untuk pengaturan bot dan profil Premium/filter, dengan invalidasi dan batas memori.
- [x] Satukan debounce seluruh tombol menjadi 2 detik dan kirim ACK tombol berat sebelum akses database.
- [x] Tambahkan graceful shutdown, satu replika, batas 1 vCPU/512 MiB dan heap 256 MiB; 93 regresi lulus, health lokal 200, SIGTERM exit 0, tanpa mengubah skema database.

## Runtime hybrid Railway + Supabase mandiri (22 Nov 2026)
- [x] Pisahkan handler HTTP dari titik masuk Supabase tanpa mengubah logika bot, pembayaran, call, atau re-engagement.
- [x] Siapkan satu server Railway, Dockerfile, health check, konfigurasi callback, dan panduan environment tanpa memindahkan webhook aktif.
- [x] Uji routing, autentikasi webhook, 86 regresi bot, dan server lokal dengan kredensial dummy; health 200, webhook palsu 403, path asing 404.
- [x] Deploy Railway di `fizatalk-golive-production.up.railway.app`; health 200, path asing 404, webhook palsu 403, dan autentikasi webhook sah 200.
- [ ] Sambungkan Lovable ke Supabase mandiri — menunggu koneksi proyek eksternal.
- [x] Jalankan delta awal 22 Nov 2026 pukul 19.32 WIB: 4.754 upsert dan 8 penghapusan; 22 tabel serta 254.540 baris tercakup terverifikasi identik dengan snapshot sumber.
- [x] Jalankan delta final 22 Nov 2026 pukul 19.41 WIB: 546 upsert dan 6 penghapusan; 22 tabel serta 254.537 baris tercakup terverifikasi identik sebelum webhook dialihkan.
- [x] Alihkan webhook resmi ke Railway tanpa membuang antrean; URL dan allowed updates cocok, tidak ada error Telegram, dan aktivitas pengguna nyata sudah masuk ke database tujuan.
- [x] Aktifkan empat pekerjaan terjadwal pada database tujuan dengan re-engagement menuju Railway; seluruh pekerjaan terjadwal backend lama sudah dihentikan.
- [x] Verifikasi `/start` melalui akun Telegram pengguna pada 22 Nov 2026 pukul 19.46 WIB; bot merespons dan menu utama muncul seperti biasa melalui Railway.

## Skrip migrasi ke Supabase mandiri (22 Nov 2026)
- [x] Buat satu DDL ringkas langsung dari katalog aktif dan validasi seluruh objek pada PostgreSQL terisolasi: 22 tabel, 274 kolom termasuk view, 60 constraint, 79 indeks, 85 fungsi, 18 policy, 7 trigger, dan 760 grant identik; impor serta pengaman eksekusi ulang lulus.
- [x] Bagi skema menjadi dua berkas di bawah batas SQL Editor dan validasi eksekusi berurutan tanpa mengubah database aktif.
- [x] Ekspor skema publik aktif: 22 tabel, 274 kolom, 85 RPC/fungsi, 79 indeks, 7 trigger, view, relasi, dan RLS.
- [x] Susun satu berkas SQL untuk proyek Supabase kosong dengan pengaman transaksi, WIB, pembatasan akses, dan petunjuk penggunaan.
- [x] Validasi impor PostgreSQL terisolasi, eksekusi ulang aman, checksum katalog, 85 fungsi identik, dan pemindaian kredensial tanpa mengubah database aktif.
- [x] Ekspor snapshot data inti per tabel tanpa mengubah database aktif; kecualikan riwayat laporan, log bot, dan klik re-engagement sesuai pilihan pengguna.
- [x] Siapkan impor transaksional dengan urutan relasi, pengaman target kosong, pemulihan sequence, dan validasi jumlah baris.
- [x] Uji ekspor-impor pada PostgreSQL terisolasi serta siapkan panduan sinkronisasi akhir sebelum webhook dipindahkan; 254.379 baris dan seluruh nilai 22 tabel terverifikasi identik.
- [x] Jalankan impor nyata pada Supabase mandiri: 254.379 baris dalam 22 tabel; jumlah dan sidik seluruh tabel identik dengan snapshot, 2.775 blokir aktif, sequence dan trigger moderasi terverifikasi.

## Pembersihan database hemat biaya (22 Nov 2026)
- [x] Audit satu kueri untuk indeks dan riwayat lama.
- [x] Hapus tiga indeks telegram_users yang tidak terpakai dan tumpang tindih; indeks re-engagement aktif tetap ada.
- [x] Hapus 653.520 laporan, 48.615 log, dan 89.487 klik berusia lebih dari 30 hari tanpa menyentuh pengguna atau sanksi aktif.
- [x] Verifikasi seluruh riwayat lama bersih dan ukuran database turun dari 866 MB menjadi 577 MB; tanpa VACUUM FULL.

## Pesan kunci dan pemulihan 99 Stars (22 Nov 2026)
- [x] Tambahkan `⚠️ Hindari pelanggaran berulang untuk mencegah pemblokiran akun.` tepat di atas instruksi “Tekan” pada tiga pesan kunci, tanpa mengubah teks lain.
- [x] Ganti seluruh keterangan dan tombol pemulihan Rp10.000 menjadi ⭐ 99 serta tetapkan invoice pemulihan 99 Stars.
- [x] Tolak pembayaran pemulihan dengan nominal atau pemilik payload yang tidak sesuai.
- [x] Tambahkan dan jalankan 81 tes aturan/regresi, deploy bot, dan pastikan 71 tes fungsi aktif lulus.
- [ ] Verifikasi tampilan dan pembayaran melalui Telegram nyata — menunggu interaksi akun Telegram.

## Penyesuaian dua laporan tautan (22 Nov 2026)
- [x] Ubah Grup Porno/VCS menjadi 2 pelapor berbeda langsung blokir 14 hari bisa tebus.
- [x] Ubah Penyebaran Data Pribadi menjadi 3 pelapor berbeda langsung blokir 14 hari bisa tebus.
- [x] Pertahankan rentang 12 jam dan aturan kategori lain; 76 regresi dan simulasi database lulus, bot aktif, data uji sudah dibersihkan.
- [ ] Verifikasi melalui Telegram nyata — menunggu interaksi akun Telegram.

## Penyesuaian sanksi per jenis laporan (22 Nov 2026)
- [x] Terapkan blokir langsung untuk fraud/doxxing (2 pelapor) dan spam/promosi (3 pelapor).
- [x] Terapkan dua kunci sebelum blokir untuk sexual/harassment dan eskalasi tanpa tebus pada pengulangan berikutnya.
- [x] Perbarui pesan, konfigurasi, dan tes tanpa membocorkan ambang kepada terlapor.
- [x] Validasi RPC dengan data sementara, jalankan 76 regresi, deploy bot, dan bersihkan data uji.
- [ ] Verifikasi melalui Telegram nyata — menunggu interaksi akun Telegram.

## Sanksi otomatis berdasarkan jenis dan frekuensi laporan (22 Nov 2026)
- [x] Hapus logika poin penalti dari aturan pelaporan aktif dan tandai sisa kolom lama sebagai tidak digunakan.
- [x] Terapkan ambang kritis 2, sedang 3, ringan 4, lonjakan 3 pelapor berbeda/30 menit, dan total 4 pelapor berbeda/12 jam melalui RPC atomik.
- [x] Tampilkan alasan pemicu sanksi pada kartu admin tanpa membocorkan ambang kepada terlapor.
- [x] Uji setiap kategori, pelapor berbeda, deduplikasi, tahap sanksi, dan 76 regresi bot; validasi database serta deploy berhasil dan data uji sudah dihapus.
- [ ] Verifikasi sanksi dan kartu melalui Telegram nyata — menunggu interaksi akun Telegram.

## Kartu laporan gabungan di chat admin (21 Nov 2026)
- [x] Tambahkan penyimpanan ringkas kartu admin per terlapor dan cuplikan bukti yang aman melalui RPC atomik.
- [x] Kirim/edit satu pesan admin per terlapor dengan hitungan, jenis laporan, cuplikan, dan tindakan admin.
- [x] Sematkan ulang saat ada pembaruan; Abaikan hanya melepas sematan tanpa mengubah pesan.
- [x] Uji aturan agregasi, deduplikasi, tindakan admin, dan regresi bot; lalu deploy.
- [ ] Verifikasi laporan dan klik admin melalui Telegram nyata — menunggu interaksi akun Telegram.

## Label Hemat dan navigasi Ganti Paket promo (18 Nov 2026)
- [x] Ubah label 35 hari menjadi (Hemat) miring dan pindahkan ⭐ ke kiri nominal paket.
- [x] Arahkan Ganti Paket pada konfirmasi promo kembali ke menu promo tanpa mereset masa berlaku satu jam.
- [x] Jalankan 62 tes regresi termasuk batas tepat satu jam; seluruhnya lulus.
- [x] Deploy telegram-webhook dan jalankan ulang tes pada fungsi aktif.
- [ ] Verifikasi tampilan dan klik melalui Telegram nyata — menunggu interaksi akun Telegram.

## Revisi harga dan label paket Premium (18 Nov 2026)
- [x] Samakan harga Stars pada tombol dan invoice untuk seluruh paket normal/promo yang direvisi.
- [x] Tambahkan coretan harga normal pada promo 30/7 hari, api hanya pada 35/7 hari, serta label miring Rekomendasi🔥 pada 35 hari.
- [x] Jalankan 59 tes regresi dan deploy bot.
- [ ] Verifikasi tampilan melalui Telegram nyata — menunggu interaksi akun Telegram.

## Pemusatan notifikasi admin ke @FizaTalkCS (18 Nov 2026)
- [x] Alihkan tujuan notifikasi pembayaran, review stiker, moderasi, verifikasi, dan notifikasi admin lainnya ke akun @FizaTalkCS (Telegram ID 7567529103).
- [x] Deploy ulang telegram-webhook, pakasir-callback, dan sakurupiah-callback; build OK.
- [ ] Verifikasi penerimaan notifikasi nyata berikutnya di akun @FizaTalkCS.

## Tombol Coba Wola pada pesan akhir chat (18 Nov 2026)
- [x] Tambahkan tombol hijau "🚀Coba Wola - Chat Bot!" ke @WolaChatBot di bawah Call Acak dan Cari Partner Baru pada pesan mengakhiri chat.
- [x] Tampilkan tombol yang sama di bawah baris penilaian partner pada pesan mencari partner baru saat Next.
- [ ] Deploy fungsi bot dan verifikasi tampilan tombol melalui Telegram nyata.

## Fallback pembayaran berurutan (17 Nov 2026)
- [ ] Alihkan DANA/GoPay gagal ke QRIS Sakurupiah pada transaksi yang sama.
- [ ] Pertahankan fallback berikutnya ke QRIS Pakasir lalu QRIS manual untuk Premium, top-up, dan pemulihan akun.
- [ ] Uji seluruh percabangan fallback, deploy bot, dan verifikasi transaksi nyata berikutnya.

## Tampilan foto partner (17 Nov 2026)
- [x] Batasi foto dan badge verifikasi berdasarkan mode kedua pengguna serta verifikasi partner, termasuk sambung ulang, tanpa query tambahan.
- [x] Jalankan 45 tes regresi (lulus) dan deploy aturan tampilan bot.
- [ ] Verifikasi tampilan melalui Telegram nyata — menunggu interaksi dua akun Telegram.

## Pelaporan kontekstual bot Telegram
- [x] Terapkan menu partner, link/username, dan media tanpa laporan diam/skip.
- [x] Terapkan kategori, bukti, peninjauan admin, dan sanksi setara Premium melalui RPC.
- [x] Lindungi penangguhan/permanen dari pembayaran pemulihan; uji aturan/RPC lalu deploy bot.
- [x] Ubah pesan setelah laporan partner biasa dipilih menjadi konfirmasi dengan tombol Cari Partner Baru.
- [ ] Verifikasi klik laporan → bukti → keputusan admin melalui Telegram nyata — menunggu interaksi akun Telegram pengguna/admin.

## Migrasi Pakasir API v2
- [x] Verifikasi kontrak API v2 dan kebutuhan kredensial.
- [x] Migrasikan pembuatan tagihan dan verifikasi callback tanpa mengubah aturan produk.
- [x] Jalankan pengujian kontrak API dan deploy.
- [x] Perbaiki pembacaan field kedaluwarsa respons v2 (`expires_at`, kompatibel `expired_at`) — penyebab tagihan Pakasir gagal dan jatuh ke QRIS manual. Deploy 18 Okt 2026.
- [ ] Verifikasi pembayaran nyata dari QR di Telegram hingga manfaat aktif — menunggu transaksi nyata pengguna; akses langsung dari sandbox mendapat HTTP 403 non-JSON.

- [x] Ubah bonus referal menjadi pilihan 3 teman untuk 1 jam atau 10 teman untuk 1 hari Premium.

- [x] Tambahkan RPC atomik untuk dua alasan penolakan cashout referral.
- [x] Tambahkan submenu alasan penolakan pada bot admin.
- [x] Terapkan blokir non-Premium dengan opsi denda/Premium dan pengecualian Premium.
- [x] Hapus akun undangan langsung beserta relasi terkait secara konsisten.
- [x] Terapkan migrasi, deploy fungsi bot, setup webhook, dan verifikasi.

## Bot Voice Call Terpisah

- [x] Tambahkan fondasi undangan `/call` atomik pada database bot lama.
- [x] Tambahkan alur Terima/Tolak dan tautan gabung bot voice baru.
- [x] Tambahkan endpoint pertukaran undangan yang ditandatangani untuk FizaVoice.
- [ ] Buat proyek Lovable Cloud dan database voice baru — menunggu proyek baru dibuat.
- [ ] Hubungkan bot Telegram voice baru — menunggu token dan username bot baru.
- [ ] Aktifkan Mini App WebRTC dan TURN cadangan — menunggu proyek baru dan kredensial TURN.

## Susunan paket Premium (2 Nov 2026)
- [x] Hapus 1 Hari dan 1 Tahun dari menu Premium normal; sisakan 1 Minggu Rp25.000, 1 Bulan Rp60.000, Ajak Teman.
- [x] Susun ulang promo 1 jam: 35 Hari Rp30.000, 30 Hari Rp28.000, 7 Hari Rp19.000, 3 Hari Rp12.000, 1 Hari Rp7.000, Abaikan; tanpa tombol referal dan tanpa 1 Tahun.
- [x] Pindahkan kontrak paket ke `_shared/premium-packages.ts`, uji susunan/tombol, lalu deploy telegram-webhook.

## Penghematan relay chat (16 Nov 2026)
- [x] Gabungkan pembacaan data pengguna dan validasi partner ke satu RPC `get_chat_envelope`.
- [x] Uji konteks idle, pasangan valid, pasangan terputus, dan regresi bot.
- [x] Deploy `telegram-webhook` dan verifikasi hasil aktif.

## Penonaktifan event log bot (16 Nov 2026)
- [x] Hapus seluruh pemanggilan `log_bot_event` dari fungsi bot tanpa mengubah alur utama atau respons error.
- [x] Jalankan 39 tes regresi, deploy empat fungsi terdampak, dan verifikasi tidak ada pemanggilan tersisa.

## Keterangan medsos pada transisi Next (24 Nov 2026)
- [x] Sisipkan keterangan medsos ~14% pada pesan transisi "Mengakhiri chat dan mencari partner baru..." bagi user yang menekan /next.
- [x] Ganti handle pada keterangan menjadi @FizaTalkBot, @FizaVoiceBot, dan @FizaTalkCS.
- [x] Jalankan 15 file tes regresi dan deploy `telegram-webhook`.

## Tombol Call Acak biru pada pesan Next (26 Nov 2026)
- [x] Tambah tombol biru "🎙️ Call Acak" di bawah tombol Wola pada pesan keterangan saat user menekan /next.
- [x] Sembunyikan tombol saat VOICE_BOT_USERNAME belum diatur.
- [x] Jalankan 6 tes keyboard dan deploy `telegram-webhook`.

## Re-engagement bertahap (28 Nov 2026)
- [x] Terapkan prioritas inaktif ≥3 hari, rotasi 40 hangat/10 lama, batch maksimal 50 tiap 10 menit pada 11.00–21.59 WIB, pacing 1,5 detik, serta berhenti saat Telegram membatasi atau transport gagal.
- [x] Blokir/buka blokir melalui RPC tanpa menghapus sanksi; penanda 2099, reset aktivitas saat unblock, dan pengaman transaksi menggantung 20 detik pada peran koneksi aplikasi (berlaku untuk koneksi baru).
- [x] 67 regresi bot/Railway lulus; uji aturan database nyata dibatalkan seluruhnya tanpa akun tersisa; deploy dua fungsi dan verifikasi HTTP 200 saat jam senyap serta penolakan webhook palsu HTTP 403.
- [ ] Aktifkan pacing dan event membership terbaru pada Railway lalu verifikasi blokir/buka blokir serta pengiriman Telegram nyata — memerlukan redeploy Railway dan interaksi akun Telegram; akses deployment/akun tidak tersedia dalam sesi ini.
