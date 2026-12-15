# Android Apps Commuter Line

Aplikasi Flutter untuk melihat jadwal KRL, merencanakan perjalanan, dan mengakses tiket Commuter Line.

- Asisten perjalanan membantu pengguna mencari rute dan melihat panduan perjalanan.
- Pemandu Kamera memakai Gemini untuk memberikan panduan. Mode eksperimen YOLO mendeteksi jalur taktil di perangkat.
- Pemandu Kamera mengirim status sesi dan kegagalan ke dashboard admin.

Versi di repo ini adalah **1.0.0 (v4013)** dengan paket Android `com.example.timetable`.

## Build Android

Repo ini memuat source Flutter. Skrip build mengambil komponen native Android dan model YOLO dari APK cadangan v4013, lalu memasukkan bundle Flutter hasil build.

Siapkan Flutter **3.41.2**, Python 3, Java, dan Android SDK Build-Tools **36.1.0**. Gunakan APK cadangan v4013 yang memuat YOLO serta debug keystore dengan sertifikat yang sama.

Skrip mencari keystore di `~/.android/debug.keystore` atau di folder `ANDROID_USER_HOME` jika variabelnya diatur. Di Windows, skrip memakai SDK di `%LOCALAPPDATA%\Android\Sdk` secara default. Atur `ANDROID_HOME` jika SDK terpasang di lokasi lain.

Jalankan dari root repo di PowerShell dan sesuaikan lokasi APK cadangan.

```powershell
python tools/build_android.py "C:\backup\com.example.timetable-v4013-admin-6.3.apk"
```

Hasil build ada di `build/timetable-v4013.apk`. Gunakan opsi `-o` untuk memilih nama atau lokasi APK yang baru jika file hasil build sudah ada.

- Masukkan API key di halaman **Pemandu Kamera** jika APK belum menyertakannya. Untuk menyertakan kunci di build lokal, isi variabel lingkungan `GEMINI_API_KEY` sebelum menjalankan build.
- Untuk signing tanpa prompt, isi variabel lingkungan `TIMETABLE_DEBUG_KEYSTORE_PASSWORD`. Simpan APK cadangan, keystore, dan kredensial di luar Git.

Jalankan `python tools/build_android.py --help` untuk melihat opsi lainnya. [Skrip build](tools/build_android.py)

## Pengujian

```powershell
flutter pub get --enforce-lockfile
flutter analyze --no-pub lib test
flutter test --no-pub
```

Tes mencakup deduplikasi alert kamera, pelaporan kegagalan analisis berulang, penutupan sesi, dan percobaan ulang setelah HTTP 401.

## Struktur repo

- Layar aplikasi, routing, dan layanan Flutter. [lib/](lib/)
- Prompt dan skema respons Gemini. [assets/](assets/)
- Tes regresi pelaporan Pemandu Kamera. [test/](test/)
- Skrip build APK. [tools/](tools/)
