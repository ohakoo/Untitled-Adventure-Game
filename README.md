# UNTITLED ADVENTURE GAME

**Pembuatan Game Co-op Roguelike Deckbuilder "Untitled Adventure Game" Pada Platform Roblox**

---

## Informasi Umum

| | |
|---|---|
| **Judul Skripsi** | Pembuatan Game Co-op Roguelike Deckbuilder "Untitled Adventure Game" Pada Platform Roblox *(sesuaikan dengan judul skripsi resmi)* |
| **Penulis** | James (535230155) |
| **Universitas** | Universitas Tarumanagara |
| **Fakultas** | Fakultas Teknologi Informasi |
| **Program Studi** | Teknik Informatika *(sesuaikan jika berbeda)* |
| **Dosen Pembimbing** | Bapak Darius Andana Haris, S.Kom., M.T.I. (Pembimbing I) |
| | Ibu Ir. Jeanny Pragantha, M.Eng. (Pembimbing II) |

---

## Deskripsi

Untitled Adventure Game adalah game co-op roguelike deckbuilder yang dibangun menggunakan Roblox Studio dengan bahasa pemrograman Luau. Satu hingga tiga pemain membentuk sebuah party dan menjelajahi dunia "The Sunken" dalam satu run yang terdiri dari dua area (Forest dan Blighted Forest), masing-masing delapan stage. Pertarungan berbasis giliran menggunakan kartu, Energy, dan Block, ditambah mekanik parry dan riposte yang menuntut ketepatan waktu saat giliran musuh. Di antara pertarungan, party memilih antara event, rest site, atau merchant. Game ini juga memiliki sistem skill tree berbasis Insight, item pasif, loadout preset, party dengan pengaturan privasi, serta tutorial berupa pertarungan latihan.

---

## Fitur Utama

- **Pertarungan kartu berbasis giliran:** kartu, Energy, Block, status effect, dan intent musuh yang terlihat.
- **Parry dan riposte:** menangkis serangan musuh dengan waktu yang tepat untuk mengurangi damage dan melancarkan serangan balik.
- **Co-op hingga 3 pemain:** party, ready check, pemungutan suara pada event, dan reward per pemain.
- **Struktur run:** 2 layer × 8 stage, dengan boss Gatekeeper (Layer 1) dan Vampire Lord (Layer 2, boss akhir).
- **Event multi-halaman, Rest Site, dan Merchant:** setiap pemain memiliki stok, Gold, dan pilihan sendiri.
- **Skill tree dan Insight:** progres permanen antar run dengan sistem preset.
- **Item dan upgrade kartu:** item pasif dengan tingkat kelangkaan, serta upgrade kartu selama run.
- **Ambience dan musik per layer:** pencahayaan, partikel, dan musik yang berbeda di setiap area.
- **Tutorial:** pertarungan latihan terpandu untuk pemain baru.

---

## Instalasi dan Menjalankan Game

### Memainkan Game

Game dapat dimainkan langsung melalui Roblox:

[**Mainkan di Roblox**](https://www.roblox.com/games/82723952744231) *(ganti dengan tautan game yang sudah dipublikasikan; saat ini berstatus Closed Alpha)*

Panduan permainan tersedia di dalam game melalui tombol **? TUTORIAL** pada menu utama.

---

### Prasyarat

- [Roblox Studio](https://create.roblox.com/)
- [Rojo](https://rojo.space/) 7.5 atau lebih baru (beserta plugin Rojo untuk Studio)
- Git

### Menjalankan dari Editor

1. Clone repository ini:
   ```bash
   git clone https://github.com/username/untitled-adventure-game.git
   ```
2. Pada folder project, jalankan server Rojo:
   ```bash
   rojo serve
   ```
3. Buka place di Roblox Studio, lalu hubungkan melalui plugin **Rojo** (**Connect**).
4. Pastikan pengaturan **Game Settings → Avatar** diatur ke **R6**, karena seluruh animasi dibuat untuk R6.
5. Tekan **Play**.

> **Catatan:** repository ini hanya berisi kode (script). Map, model musuh, scene event, dan aset lain di `Workspace` tidak disertakan dan berada di place file Roblox.

### Mode Studio

*Teleport* tidak berfungsi di Studio, sehingga atribut `StudioMode` pada `ServerMode` menentukan perilakunya:

| Mode | Fungsi |
|------|--------|
| `Menu` (default) | Menampilkan menu utama; **Start Run** menjalankan run pada server yang sama |
| `Run` | Melewati menu dan langsung masuk ke ready check untuk pengujian combat cepat |

---

## Lingkungan Pengembangan

| Komponen | Keterangan |
|----------|------------|
| **Engine** | Roblox Studio |
| **Bahasa Pemrograman** | Luau |
| **Sinkronisasi Kode** | Rojo 7.5+ (dikelola melalui Rokit) |
| **Penyimpanan Data** | Profil meta pemain (Insight, preset, pengaturan) dan MemoryStore untuk Rejoin Run |
| **Arsitektur Server** | Menu server (publik) dan Run server (reserved server melalui TeleportService) |
| **Animasi** | Moon Animator dengan sistem marker (VFX, Sound, CameraShake, Projectile, Impact) |
| **Target Platform** | Roblox (PC, mobile, konsol; mendukung input mouse, sentuh, dan gamepad) |

---

## Struktur Repository

```
.
├── default.project.json      # Konfigurasi Rojo
├── rokit.toml                # Versi tool (Rojo)
└── src/
    ├── ReplicatedStorage/    # Data game (kartu, item, event, skill tree), sistem bersama
    ├── ServerScriptService/  # Layanan server (CoreServices, CombatServices)
    ├── ServerStorage/        # Tool pengembangan
    ├── StarterGui/           # Script antarmuka
    └── StarterPlayer/        # Script klien (ClientControllers)
```

---

## Aset Eksternal

| Aset | Fungsi |
|------|--------|
| Moon Animator | Pembuatan animasi karakter dan musuh |
| Aset dari Roblox Creator Store | *(isi daftar model, tekstur, dan efek yang digunakan)* |
| Musik latar | *(isi judul dan sumber lagu pada folder `BGM`)* |
| Efek suara | *(isi sumber efek suara)* |

---

*James — Universitas Tarumanagara, Fakultas Teknologi Informasi, 2026*
