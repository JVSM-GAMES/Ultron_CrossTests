#!/usr/bin/env bash
set -euo pipefail

ULTRON_BIN="${ULTRON_BIN:-/usr/local/bin/ultron}"
ROOT_DIR="$(cd "$(dirname "$0")/../../.." && pwd)"
GAME_SRC="${GAME_SRC:-$ROOT_DIR/Site/games/breakout.ult}"
OUT_DIR="${OUT_DIR:-/tmp/ultron_gfx_artifacts}"

rm -rf "$OUT_DIR"
mkdir -p "$OUT_DIR"

echo "==> [1/4] Compilando jogo 2D + cena 3D multiplataforma (.ult -> nativo + WASM Reactor)"
(
  cd "$ROOT_DIR/Site"
  "$ULTRON_BIN" compilar "$GAME_SRC" -o "$OUT_DIR/breakout_native" >/dev/null
  "$ULTRON_BIN" compilar "$GAME_SRC" --target web -o "$OUT_DIR/breakout.wasm" >/dev/null
  "$ULTRON_BIN" compilar "$ROOT_DIR/Site/games/demo3d.ult" -o "$OUT_DIR/demo3d_native" >/dev/null
  "$ULTRON_BIN" compilar "$ROOT_DIR/Site/games/demo3d.ult" --target web -o "$OUT_DIR/demo3d.wasm" >/dev/null
)

echo "==> [2/4] Executando binarios nativos 2D e 3D (180 frames @ 60 FPS + audio PCM 44.1 kHz)"
(
  cd "$OUT_DIR"
  ./breakout_native
  ./demo3d_native
)

echo "==> [3/4] Convertendo prints (PNG) e gravando videos com audio (MP4) via ffmpeg"
if command -v ffmpeg >/dev/null 2>&1; then
  ffmpeg -y -loglevel error -i "$OUT_DIR/screenshot_inicio.ppm" "$OUT_DIR/screenshot_inicio.png"
  ffmpeg -y -loglevel error -i "$OUT_DIR/screenshot_acao.ppm" "$OUT_DIR/screenshot_acao.png"
  ffmpeg -y -loglevel error \
    -f rawvideo -pixel_format rgba -video_size 320x240 -framerate 60 -i "$OUT_DIR/frames.rgba" \
    -i "$OUT_DIR/audio.wav" \
    -c:v libx264 -pix_fmt yuv420p -c:a aac -shortest "$OUT_DIR/gameplay.mp4"
  ffmpeg -y -loglevel error -i "$OUT_DIR/screenshot_3d_inicio.ppm" "$OUT_DIR/screenshot_3d_inicio.png"
  ffmpeg -y -loglevel error -i "$OUT_DIR/screenshot_3d_acao.ppm" "$OUT_DIR/screenshot_3d_acao.png"
  ffmpeg -y -loglevel error \
    -f rawvideo -pixel_format rgba -video_size 320x240 -framerate 60 -i "$OUT_DIR/frames_3d.rgba" \
    -i "$OUT_DIR/audio_3d.wav" \
    -c:v libx264 -pix_fmt yuv420p -c:a aac -shortest "$OUT_DIR/demo3d.mp4"
fi

echo "==> [4/4] Validando integridade visual (PNG/PPM), audio (WAV RMS) e WASM Reactor (60 FPS)"
python3 - "$OUT_DIR" << 'PYEOF'
import os, sys, wave, struct, math

out = sys.argv[1]

def read_ppm(path):
    with open(path, "rb") as f:
        magic = f.readline().strip()
        assert magic == b"P6", magic
        dims = f.readline().strip().split()
        w, h = int(dims[0]), int(dims[1])
        maxv = f.readline().strip()
        assert maxv == b"255", maxv
        data = f.read()
        assert len(data) == w * h * 3, (len(data), w, h)
        return w, h, data

w1, h1, d1 = read_ppm(os.path.join(out, "screenshot_inicio.ppm"))
w2, h2, d2 = read_ppm(os.path.join(out, "screenshot_acao.ppm"))
assert (w1, h1) == (320, 240) and (w2, h2) == (320, 240)
assert d1 != d2, "Frames inicial e de acao sao identicos — jogo nao animou!"

colors = set(d1[i:i+3] for i in range(0, len(d1), 3))
assert len(colors) >= 5, f"Poucas cores no framebuffer: {len(colors)}"

wav_path = os.path.join(out, "audio.wav")
with wave.open(wav_path, "rb") as wf:
    assert wf.getnchannels() == 1 and wf.getsampwidth() == 2 and wf.getframerate() == 44100
    nframes = wf.getnframes()
    assert nframes > 2000, f"Audio muito curto: {nframes}"
    raw = wf.readframes(nframes)
    samples = struct.unpack(f"<{nframes}h", raw)
    rms = math.sqrt(sum(s * s for s in samples) / len(samples))
    assert rms > 100.0, f"Audio silencioso (RMS={rms})"

mp4_path = os.path.join(out, "gameplay.mp4")
if os.path.exists(mp4_path):
    assert os.path.getsize(mp4_path) > 4000, "gameplay.mp4 muito pequeno"
    assert os.path.getsize(os.path.join(out, "screenshot_inicio.png")) > 500
    assert os.path.getsize(os.path.join(out, "screenshot_acao.png")) > 500

print(f"✅ Nativo OK: 320x240 ({len(colors)} cores, frames distintos), WAV {nframes} samples (RMS={rms:.1f}), MP4={os.path.getsize(mp4_path) if os.path.exists(mp4_path) else 0} B")
PYEOF

if command -v node >/dev/null 2>&1; then
node - "$OUT_DIR/breakout.wasm" << 'JSEOF'
const fs = require("fs");
const bytes = fs.readFileSync(process.argv[2]);
let inst;
const wasi = new Proxy({
  fd_write(_fd, _iovs, _len, nw) { new DataView(inst.exports.memory.buffer).setUint32(nw, 0, true); return 0; },
  fd_fdstat_get(_fd, buf) { const m = new DataView(inst.exports.memory.buffer); m.setUint8(buf, 2); m.setUint16(buf+2, 0, true); return 0; },
  fd_prestat_get() { return 8; },
  fd_prestat_dir_name() { return 8; },
  proc_exit() {},
  environ_sizes_get(c, s) { const m = new DataView(inst.exports.memory.buffer); m.setUint32(c,0,true); m.setUint32(s,0,true); return 0; },
  args_sizes_get(c, s) { const m = new DataView(inst.exports.memory.buffer); m.setUint32(c,0,true); m.setUint32(s,0,true); return 0; },
  clock_time_get(_id, _p, outPtr) { const m = new DataView(inst.exports.memory.buffer); m.setBigUint64(outPtr, BigInt(Date.now()) * 1000000n, true); return 0; },
}, { get(t, k) { return k in t ? t[k] : (() => 0); } });

inst = new WebAssembly.Instance(new WebAssembly.Module(bytes), { wasi_snapshot_preview1: wasi });
if (typeof inst.exports._initialize === "function") inst.exports._initialize();
inst.exports.jogo_init();
inst.exports.jogo_render();
const w = inst.exports.ultron_gfx_width();
const h = inst.exports.ultron_gfx_height();
if (w !== 320 || h !== 240) throw new Error(`Dimensoes WASM invalidas: ${w}x${h}`);
const ptr = inst.exports.ultron_gfx_fb_ptr();
const snap1 = Buffer.from(new Uint8Array(inst.exports.memory.buffer, ptr, w * h * 4));

let totalAudio = inst.exports.ultron_audio_len();
inst.exports.ultron_audio_clear();

for (let i = 0; i < 120; i++) {
  inst.exports.ultron_gfx_set_key(39, i % 40 < 20 ? 1 : 0);
  inst.exports.ultron_gfx_set_key(37, i % 40 >= 20 ? 1 : 0);
  inst.exports.jogo_update();
  inst.exports.jogo_render();
  totalAudio += inst.exports.ultron_audio_len();
  inst.exports.ultron_audio_clear();
}
const snap2 = Buffer.from(new Uint8Array(inst.exports.memory.buffer, ptr, w * h * 4));
if (snap1.equals(snap2)) throw new Error("Framebuffer WASM nao mudou apos 120 frames!");
if (totalAudio < 2000) throw new Error("Audio WASM insuficiente: " + totalAudio);
console.log(`✅ WASM Reactor OK: ${(bytes.length/1024).toFixed(1)} KB, 320x240, 120 frames animados, ${totalAudio} audio samples PCM`);
JSEOF
fi
