<div align="center">

<img src="src-tauri/icons/128x128.png" width="96" alt="Ikon QBot">

# QBot

**Dynamic Island + maskot Mochi untuk Arch Linux (Niri / Wayland), terhubung ke Hermes Agent.**

Setujui izin agent, pantau sesi Claude Code / OpenCode / Hermes, jawab pertanyaan
agent, dan simpan catatan — langsung dari island di atas layar.

![Linux](https://img.shields.io/badge/Linux-Wayland-FCC624?logo=linux&logoColor=black)
![Quickshell](https://img.shields.io/badge/Quickshell-QML-41CD52?logo=qt)
![Python](https://img.shields.io/badge/Python-bridge-3776AB?logo=python&logoColor=white)
![License: MIT](https://img.shields.io/badge/license-MIT-green)

</div>

QBot adalah port dari [Coucou](docs/README-coucou-windows.md) (Mochi Dynamic
Island companion) agar berjalan native di **Arch Linux + Niri (Wayland)** dengan
backend integrasi **Hermes Agent**.

## Fitur

- **Approval Hermes** — tombol Reject / Run untuk request asli dari Hermes.
- **Status agent coding** — sesi Claude Code dan OpenCode: bekerja, butuh izin, selesai.
- **Jawab izin & pertanyaan** agent langsung dari island.
- **Catatan cepat** — `qs ... ipc call qbot note` (mis. `Mod+N`) membuka kolom teks di capsule; Enter simpan, Esc tutup.
- **Git dari island** — tab Kerja → Git (`qs ... ipc call qbot git`, mis. `Mod+G`, atau tombol Git di Sistem → Tools). Pilih repo di `~/Projects`, klik file untuk add/unstage, tulis pesan commit (✨ meminta LLM Hermes menulisnya dari diff), lalu Commit (Ctrl+Enter), Pull, atau Push. Klik chip branch untuk pindah/buat branch dan merge branch lain ke branch aktif (konflik bisa dibatalkan). Tombol PR membuat pull request lewat `gh` dan otomatis push branch dulu. Push atau merge ke `main`/`master` perlu klik dua kali. QBot ikut bekerja: membawa 📦/📥/✉️ sesuai aksi, melompat saat push, berputar dengan konfeti saat berhasil, gemetar pusing saat konflik.
- **Alert dev server** — notifikasi saat `serve` atau `npm run dev` mati sendiri.
- **HUD sistem** — volume, brightness, charger, baterai lemah (20/10/5%), dan perangkat Bluetooth tampil sebentar di capsule.
- **Interview Assist** — popup di pojok layar yang mendengarkan lawan bicara (audio Zoom/Meet atau mikrofon), mentranskrip dengan Whisper lokal, lalu menulis saran jawaban berdasarkan profil/CV di `~/.config/hermes-coucou/interview_profile.md`. Buka dari Sistem → Tools → Interview. Popup bisa digeser dan diperkecil; transkrip tersimpan di `~/.local/share/hermes-coucou/interviews/`.
- **Drop QBot ke layar** — drag robot dari panel lalu jatuhkan; pilih aksinya: **Terjemahkan** (paragraf terdekat), **Jelaskan error** (teks di sekitar error terminal: penyebab + langkah perbaikan), atau **Ringkas layar** (seluruh isi layar + nama jendela aktif). Teks dibaca dengan OCR (tesseract) lalu diolah LLM Hermes. Bahasa OCR diatur lewat `HERMES_COUCOU_OCR_LANGS` (default `eng+spa`).
- **Perintah suara** — "halo qbot, buka chromium dan buka youtube": dikenali lokal, dijalankan, dan dibalas dengan suara.
- **Now Playing + lirik** — saat Spotify diputar island jadi mini player (cover berputar, baris lirik aktif, visualizer); tab **Musik** berisi cover, kontrol, dan lirik tersinkron dari [LRCLIB](https://lrclib.net) (hanya judul, artis, durasi yang dikirim).
- **Cuaca & waktu sholat** — capsule menampilkan sebentar "Waktunya sholat Maghrib · 17:59" tepat saat waktunya, cuaca pagi sekali sehari (06.00–11.00), dan peringatan bila hujan diperkirakan dalam 2 jam. Jadwal sholat dihitung lokal (metode Kemenag: Subuh 20°, Isya 18°, ihtiyat 2 menit, selisih ±2 menit dari jadwal resmi); cuaca dari [Open-Meteo](https://open-meteo.com) (hanya koordinat kota yang dikirim). Ganti kota: `qs ... ipc call qbot lokasi "Bandung"`; cek sekarang: `ipc call qbot sky`; matikan: `skyprayer false` / `skyweather false`.
- **Efek suara** — bunyi saat izin masuk, task selesai, atau gagal (Sistem → Tools untuk mematikan).
- **Sapaan harian** — sekali per hari Mochi menyapa sesuai jam dengan ringkasan hari aktif terakhir.
- **Mochi punya suasana** — berkeringat saat CPU ≥ 90%, berjoget saat musik diputar, mengantuk pukul 23.00–05.00.
- **5 tema** — Zinc, Catppuccin, Tokyo Night, Gruvbox, Nord (tombol ◐ di panel kiri).
- **Panel 4 grup** — Agent (Hermes + sesi coding), Kerja (Dev Server),
  Sistem (CPU/RAM, Tools), Catatan.

## Arsitektur

```
run.sh
└── Quickshell (layer-shell overlay) → linux-app/HermesMochi.qml
    ├── QCoreBot.qml               robot 3D Q-Core Bot (Qt Quick 3D) & animasi
    ├── voice.py                   perintah suara "halo qbot" (dipakai bridge)
    ├── mochi_bridge.py --stdio    bridge: HTTP lokal + WebSocket Hermes
    │     stdout = event NDJSON (langsung ke QML, tanpa polling /tmp)
    │     stdin  = perintah QML (decision, launch, media, notes)
    ├── bridge_client.py           klien HTTP ber-token (watcher & CLI)
    └── hermes_watcher.py          pantau SQLite Hermes → event
```

Catatan: implementasi aktif adalah Quickshell/QML. Electron (`electron-main.js`)
dan Tauri (`src-tauri/`) adalah jalur legacy yang tidak dipakai `run.sh`.

## Dependensi

Wajib:

- `quickshell`
- `qt6-quick3d` — robot 3D Q-Core Bot
- `python` (bridge & klien)
- `python-websockets` — **tanpa ini approval Hermes tidak tersambung**
  (`run.sh` otomatis memakai venv Hermes bila system python tidak punya)

Opsional / fitur:

- `python-psutil` — tab Status sistem
- `playerctl` — kontrol media dari perintah suara
- `cava` — visualizer mini player saat musik diputar
- `wl-clipboard` — salin catatan
- `gh` — buat pull request dari popup Git (opsional)
- `grim` + `slurp` — tombol screenshot
- `lsof`, `pgrep` — deteksi proses Hermes
- `pipewire` (`pw-play`) — efek suara notifikasi

## Cara Menjalankan

```bash
git clone https://github.com/RiskiWahyuSaputra/Qbot.git
cd Qbot
./run.sh
```

`run.sh` memilih interpreter bridge (system python atau venv Hermes) lewat
`HERMES_COUCOU_PYTHON`, lalu menyalakan Quickshell. Peringatan dependensi
dicetak ke stderr bila ada yang kurang.

Preferensi (avatar, tab terakhir, dll.) tersimpan di
`~/.config/hermes-coucou/settings.json`.

## Hotkey & IPC

QBot bisa dikendalikan dari luar lewat IPC Quickshell:

```bash
QBOT=~/Projects/project-web/hermes-coucou/linux-app/HermesMochi.qml   # sesuaikan
qs -p $QBOT ipc call qbot toggle        # buka/tutup island
qs -p $QBOT ipc call qbot open          # buka (juga memberi fokus ke kartu izin)
qs -p $QBOT ipc call qbot close
qs -p $QBOT ipc call qbot tab status    # buka langsung ke tab tertentu
# tab: agent, dev, status, tools, notes, music
qs -p $QBOT ipc call qbot theme nord     # zinc, catppuccin, tokyonight, gruvbox, nord
qs -p $QBOT ipc call qbot sound false    # matikan efek suara
qs -p $QBOT ipc call qbot mood dance     # coba ekspresi (sleepy, sweat, dance, …); "" = otomatis
qs -p $QBOT ipc call qbot status         # state QBot sebagai JSON
qs -p $QBOT ipc call qbot chat           # buka/tutup chat Claude
qs -p $QBOT ipc call qbot git            # buka/tutup tab Git di island
qs -p $QBOT ipc call qbot lokasi Bandung # kota untuk cuaca & jadwal sholat
qs -p $QBOT ipc call qbot sky            # cuaca + sholat berikutnya
qs -p $QBOT ipc call qbot ask "pertanyaan"  # buka chat Claude dan langsung bertanya
qs -p $QBOT ipc call qbot interview        # buka/tutup popup Interview Assist
qs -p $QBOT ipc call qbot interviewrec     # mulai/stop rekaman interview
```

Contoh keybind Niri (`~/.config/niri/config.kdl`, di dalam `binds { }`):

```kdl
Mod+Space { spawn "qs" "-p" "/path/ke/Qbot/linux-app/HermesMochi.qml" "ipc" "call" "qbot" "toggle"; }
```

Island yang dibuka lewat hotkey langsung menerima keyboard; `Esc` menutupnya.

| Tombol | Di panel | Di kartu izin | Di kartu pertanyaan |
|---|---|---|---|
| `1`–`4` | grup Agent / Kerja / Sistem / Catatan | – | pilih opsi (`1`–`9`) |
| `←` `→` / `Tab` | sub-tab sebelumnya/berikutnya | – | – |
| `Y` | – | Izinkan (sengaja bukan `Enter`) | – |
| `Enter` | – | – | Lanjut/Kirim |
| `N` | – | Tolak | – |
| `A` | – | Selalu izinkan (bila ditawarkan) | – |
| `T` | – | Jawab di terminal | Jawab di terminal |
| `Backspace` | – | – | pertanyaan sebelumnya |
| `Esc` | tutup island | lepas fokus | lepas fokus |

Kartu yang muncul sendiri menerima keyboard setelah diklik sekali, atau
langsung bila dibuka dengan `qbot open`.

## Approval Hermes

- Request approval **asli** datang dari WebSocket Hermes, punya
  `session_id` + `request_id`, dan menampilkan tombol **Reject / Run**.
- Keputusan hanya dianggap berhasil setelah Hermes mengirim ACK JSON-RPC yang
  terkorelasi. Bila gagal/timeout, tombol tetap terbuka dan status menunjukkan
  kegagalan — tidak pernah "Approved" palsu.
- Event demo (`send-event.py` / `test_approval_flow.py`) hanya tampil sebagai
  **info**, tanpa tombol, karena tidak ada request asli yang bisa dikonfirmasi.

## Status Agent Coding (Claude Code & OpenCode)

QBot memantau sesi Claude Code dan OpenCode: project, sedang bekerja /
butuh izin / selesai, dan tool terakhir.

```bash
python3 linux-app/agent_hooks_install.py              # pasang keduanya
python3 linux-app/agent_hooks_install.py --uninstall  # lepas entri QBot saja
# --claude atau --opencode untuk memilih salah satu
```

- **Claude Code**: hook di `~/.claude/settings.json` → `linux-app/claude_hook.py`
  (backup settings dibuat otomatis, hook milik kamu tidak disentuh).
- **OpenCode**: symlink `~/.config/opencode/plugins/coucou.js` →
  `linux-app/opencode/coucou.js`.
- Pill notifikasi menampilkan logo sumber (Hermes / Claude Code / OpenCode),
  chip project, titik animasi saat **task diterima**, centang + durasi saat
  **task selesai**, dan bar hitung mundur. Pill kecil menampilkan logo tiap agent
  dengan cincin warna status (biru bekerja, oranye butuh izin, hijau selesai).
- Tab **Agent** → kartu *Agent Coding*: semua sesi dan langkah terakhirnya.
- **Riwayat** di tab Agent: task diterima/selesai/gagal (dengan durasi) dan
  keputusan izin, tersimpan di `~/.local/share/hermes-coucou/activity.json`.
- Hook/plugin tidak pernah menahan agent: timeout 0,4 dtk, error ditelan,
  selalu sukses walau QBot mati. Izin tetap dijawab di terminal.
- Logo ada di `linux-app/assets/` (diambil dari tema ikon lokal); maskot crab
  Claude di `linux-app/assets/characters/claude.svg`.
- **Limit Claude** di tab Agent: bar pemakaian *Sesi* (jendela 5 jam) dan
  *Minggu* (7 hari) beserta hitung mundur reset, plus notifikasi saat melewati
  75% dan 90%. Sumbernya statusline Claude Code (`linux-app/claude_statusline.py`,
  dipasang installer bila belum ada statusLine lain), yang menyimpan data terakhir
  di `~/.local/share/hermes-coucou/claude_limits.json`. Hanya untuk akun Pro/Max,
  dan baru terisi setelah respons pertama di sesi Claude Code.

### Chat dengan Claude (Mod+Shift+C)

Island bisa menjadi panel chat Claude: `Mod+Shift+C` (atau klik crab Claude di tab
Agent) membuka panel, `Enter` mengirim, `Esc` menutup (percakapan tetap ada,
tombol **Baru** memulai dari awal). Jawaban di-stream dengan Markdown dan blok
kode, crab mengangguk selama Claude menjawab, dan tombol **Salin** muncul saat
jawaban di-hover. Bila panel ditutup sebelum jawaban selesai, hasilnya muncul
sebagai notifikasi.

Di belakangnya tiap pesan menjalankan `claude -p` (stream-json, lanjut lewat
`--resume`) memakai login Claude Code yang sudah ada. Konteksnya sengaja ramping
(`--safe-mode`, tanpa MCP/skill, system prompt pendek, hanya WebSearch/WebFetch):
sekitar 2 ribu token per giliran, bukan ~120 ribu seperti sesi Claude Code penuh.
Chat ini tidak bisa membaca file atau menjalankan perintah, dan tidak dilaporkan
sebagai sesi agent (`COUCOU_CHAT=1` membuat `claude_hook.py` diam). Batas sesi
ikut diperbarui dari `rate_limit_event` tiap jawaban.

Keybind Niri:

```kdl
Mod+Shift+C { spawn "qs" "-p" "/path/ke/linux-app/HermesMochi.qml" "ipc" "call" "qbot" "chat"; }
```

### Notifikasi ke HP (ntfy, opsional)

Bila izin/pertanyaan dibiarkan menunggu, QBot bisa mengirim notifikasi ke HP
lewat [ntfy](https://ntfy.sh). Pasang aplikasi ntfy, langganan topik yang sulit
ditebak, lalu:

```bash
qs -p $QBOT ipc call qbot ntfy https://ntfy.sh/qbot-<topik-acak-anda>
qs -p $QBOT ipc call qbot ntfydelay 60   # detik menunggu sebelum dikirim (default 60)
qs -p $QBOT ipc call qbot ntfy ""         # matikan
```

Isi notifikasi hanya nama agent dan project, **tanpa isi perintah** (bisa memuat
token), karena topik di ntfy.sh publik bagi siapa pun yang tahu namanya. Notifikasi
tidak punya tombol Izinkan/Tolak: bridge sengaja hanya mendengarkan di
`127.0.0.1`, jadi jawabannya tetap dari island atau terminal.

### Auto-izin perintah aman (opsional, default Off)

Tombol **Auto-izin aman** di kartu Agent Coding (atau `qbot autosafe true`)
membuat izin Bash diizinkan otomatis **hanya** untuk perintah baca-saja:
`git status/diff/log/show`, `ls`, `pwd`, `cat`, `head`, `tail`, `wc`, `grep`,
`rg`, `find`, `du`, `df`, `which`, `stat`.

Perintah ditolak dari auto-izin (tetap ditanyakan) bila mengandung operator shell
(`; & | $ \` < > ( ) { }`), tanda kutip, backslash, baris baru, atau opsi yang
menulis/menjalankan program (`find -exec/-delete`, `rg --pre`, `git --output`).
Pemeriksaan memakai perintah utuh dari hook, bukan teks tampilan yang terpotong;
perintah lebih dari 4000 karakter selalu ditanyakan. Setiap auto-izin tercatat di
Riwayat.

### Menjawab izin & pertanyaan dari island

Saat agent minta izin menjalankan sesuatu, atau mengajukan pertanyaan pilihan,
island menampilkan kartu interaktif:

- **Izin**: perintah yang akan dijalankan, tombol **Tolak / Selalu izinkan /
  Izinkan** ("Selalu" hanya muncul bila agent menawarkan aturan izin).
- **Pertanyaan**: pilihan bernomor (klik = jawab untuk single-select,
  checkbox + **Kirim** untuk multi-select), kolom **Jawaban lain…**, dan
  **Lanjut/Kembali** untuk beberapa pertanyaan sekaligus.
- **Jawab di terminal** selalu tersedia; banyak permintaan masuk antrean (1/N).
- Approval Hermes tetap didahulukan; kartu lain muncul lagi setelahnya.

| Agent | Izin | Pertanyaan |
|---|---|---|
| Claude Code | hook `PermissionRequest` | `AskUserQuestion` (hook `PreToolUse`) |
| OpenCode | event `permission.asked` | event `question.asked` |
| Hermes | approval (Run/Reject) | `clarify.request` |

Uji kartunya tanpa agent sungguhan (jawabanmu dicetak di terminal):

```bash
./test-request.py izin          # Tolak / Selalu izinkan / Izinkan
./test-request.py pertanyaan    # single-select
./test-request.py multi         # 2 pertanyaan: single + multi-select
./test-request.py bebas         # ketik jawaban sendiri
./test-request.py semua         # semuanya sekaligus (antrean 1/N)
# opsi: --agent opencode (logo), --tunggu 300
```

Claude Code menunggu jawaban island maksimal 90 detik (ubah dengan env
`HERMES_COUCOU_CLAUDE_WAIT` pada proses Claude Code); setelah itu, atau bila
QBot mati, Claude bertanya di terminal seperti biasa. OpenCode dan Hermes
tetap menampilkan prompt di TUI-nya sendiri; jawaban mana pun yang lebih dulu
dipakai dan kartu di island ikut tertutup.

## Perintah Suara

Panggil **"halo qbot"** lalu ucapkan perintah, atau langsung sekaligus:
"halo qbot, buka chromium dan buka youtube". Mochi melambai saat dipanggil,
berpikir saat memproses, lalu merayakan (berhasil) atau pusing (gagal), dan
balasannya dibacakan.

```
parec (mic) -> deteksi jeda -> faster-whisper (lokal) -> wake word "qbot"
            -> aturan lokal / LLM (hanya teks) -> aksi daftar putih -> island + TTS
```

Contoh yang dipahami tanpa LLM: "buka chromium", "buka github di firefox",
"cari lagu lofi di youtube", "naikkan volume", "lagu berikutnya", "jeda",
"screenshot", "jam berapa". Selain itu (obrolan, pertanyaan, kalimat bebas)
ditafsirkan LLM Hermes. Aksi yang bisa dijalankan hanya: buka aplikasi (dari
file `.desktop`), buka URL http/https / cari di YouTube-Google (opsional di
browser tertentu), media, volume, dan screenshot. LLM tidak pernah
menjalankan perintah shell.

- Tombol mic di panel kiri (sebelah ◐) menyalakan/mematikan; status tersimpan.
- Saat menyala, mikrofon terus didengarkan **di mesin ini**. Ucapan > 8 dtk tanpa
  dipanggil diabaikan sebelum ditranskrip agar CPU tetap ringan.
- Balasan suara: jalankan `scripts/setup-voice.sh` sekali (piper + suara
  `id_ID-news_tts-medium` di `~/.local/share/hermes-coucou/piper`). Tanpa
  piper dipakai `espeak-ng` bila ada, atau balasan hanya berupa teks.

| Env | Default | Keterangan |
|---|---|---|
| `HERMES_COUCOU_VOICE_WHISPER` | `small` | `base` lebih ringan, kurang akurat |
| `HERMES_COUCOU_VOICE_LANG` | `id` | bahasa ucapan |
| `HERMES_COUCOU_PIPER` / `HERMES_COUCOU_PIPER_VOICE` | venv & suara di atas | piper/suara lain |
| `HERMES_COUCOU_INTERVIEW_MODEL` / `_BASE_URL` / `_API_KEY` | dari `~/.hermes/config.yaml` (+ `.env`) | LLM untuk jawaban suara (nama lama, dipakai bersama `interview.py`) |

## Mengirim Event Demo ke QBot

```bash
# Tool sedang berjalan
./send-event.py PreToolUse '{"tool_name": "bash", "tool_input": {"command": "git status"}}'

# Tampilan approval (info saja, tanpa tombol)
./send-event.py PermissionRequest '{"tool_name": "terminal", "message": "Dangerous command: rm -rf /tmp/demo_test"}'

# Sukses / Finish (Mochi lompat senang)
./send-event.py StopSuccess '{"message": "Deploy selesai!"}'
```

## Keamanan Lokal

- HTTP bridge hanya `127.0.0.1` dan wajib token acak per-run di
  `$XDG_RUNTIME_DIR/hermes-coucou/bridge.token` (mode 0600).
- Request dengan header `Origin` browser ditolak.
- `/launch` hanya menerima nama aksi terdaftar (editor, terminal, files,
  screenshot, volume, open_url, open_project) — tanpa shell bebas.
- Catatan disimpan atomik setelah validasi payload.

## Troubleshooting

| Gejala | Penyebab / solusi |
|---|---|
| Tombol approval tidak muncul | Bridge belum tersambung ke Hermes: cek `websockets` terpasang, `hermes_cli.main serve` berjalan |
| Status "Hermes Offline" | Proses Hermes tidak ditemukan atau token/port belum terbaca |
| Perintah ditolak 401 | Bridge lama masih jalan / token beda instance — lihat `pgrep -af mochi_bridge` |
| Port 4848 sudah terpakai | Matikan bridge lama sebelum menjalankan instance baru |
| Layout QML aneh | `qmllint --ignore-settings linux-app/HermesMochi.qml` |

Diagnostik bridge (termasuk alasan kegagalan approval) dicetak ke **stderr**,
terlihat di terminal tempat `./run.sh` dijalankan.

## Lisensi & Kredit

MIT. Berbasis [Coucou](docs/README-coucou-windows.md) — maskot Mochi dan desain
island berasal dari proyek tersebut.
