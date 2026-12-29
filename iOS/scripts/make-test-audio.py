"""Speaks tests/texte/*.txt with macOS voices into canonical 16 kHz mono WAVs (macOS only).

    python3 iOS/scripts/make-test-audio.py out/ [05-dialog …]

Dialog files ("ANNA: …") get one voice per role, others are read by Anna.
"""
import pathlib
import re
import subprocess
import sys
import tempfile
import wave

VOICES = {"DU": "Reed (German (Germany))", "ANNA": "Anna", "EDDY": "Grandpa (German (Germany))"}
TEXTS = pathlib.Path(__file__).resolve().parents[2] / "tests" / "texte"


def speak(text, voice):
    with tempfile.NamedTemporaryFile(suffix=".wav") as f:
        subprocess.run(["say", "-v", voice, "-o", f.name, "--data-format=LEI16@16000", text], check=True)
        with wave.open(f.name) as w:
            return w.readframes(w.getnframes())


out = pathlib.Path(sys.argv[1])
out.mkdir(parents=True, exist_ok=True)
for txt in sorted(TEXTS.glob("*.txt")):
    if sys.argv[2:] and txt.stem not in sys.argv[2:]:
        continue
    pcm = b""
    for line in txt.read_text(encoding="utf-8").splitlines():
        if not line.strip() or line.startswith("#"):
            continue
        m = re.match(r"([A-ZÄÖÜ]+):\s*(.*)", line)
        voice, text = (VOICES.get(m[1], "Anna"), m[2]) if m else ("Anna", line)
        pcm += speak(text, voice) + bytes(16000)   # half a second of silence
    with wave.open(str(out / f"{txt.stem}.wav"), "wb") as w:
        w.setnchannels(1); w.setsampwidth(2); w.setframerate(16000)
        w.writeframes(pcm)
    print(txt.stem, len(pcm) // 32000, "s")
