"""Launch the Windows fork with a private, short-lived Russian voice endpoint."""
import ctypes
from contextlib import ExitStack
import http.client
import json
import os
from pathlib import Path
import secrets
from http.server import BaseHTTPRequestHandler, HTTPServer
import subprocess
import sys
import threading

import voice_catalog as voices

engine = voices.Engine()

ROOT = Path(__file__).resolve().parent
TOKEN = secrets.token_hex(32)
ready = threading.Event()
# Only these built-in prompts are cached. Never retain arbitrary replies or screen text.
PROMPTS = ("Готово.", "Открыл.", "Слушаю.", "Слышу вас.", "Пожалуйста.", "Чем могу помочь?", "Здравствуйте.")
prompts = {}


VOICES = ("baya", "kseniya", "xenia", "aidar", "eugene")
DEFAULT = "baya"
RATE = 24000
PREVIEW = voices.PREVIEW
MODEL_SHA256 = "50081637b602126ee06cb3bc8a744d25651d2da149ee8864b9a379bfdd934437"
tts = None


def prepare():
    global tts
    try:
        import hashlib
        import torch
        path = ROOT / "speech-models" / "v5_5_ru.pt"
        with path.open("rb") as model:
            if hashlib.file_digest(model, "sha256").hexdigest() != MODEL_SHA256:
                raise ValueError("Проверьте файл Silero")
            model.seek(0)
            torch.set_num_threads(5)
            tts = torch.package.PackageImporter(model).load_pickle("tts_models", "model")
        for phrase in PROMPTS:
            prompts[(DEFAULT, phrase)] = synthesize(phrase)
    except Exception:
        tts = None
        if "--check" in sys.argv or "--check-voice" in sys.argv:
            raise
    finally:
        ready.set()


def spoken(text, voice):
    import re
    from num2words import num2words

    def units(n, forms):
        index = 2 if 11 <= n % 100 <= 14 else 0 if n % 10 == 1 else 1 if 2 <= n % 10 <= 4 else 2
        return forms[index]

    def time_words(match):
        h, m = map(int, match.groups())
        hour = num2words(h, lang="ru") + " " + units(h, ("час", "часа", "часов"))
        if not m:
            return hour + " ровно"
        minutes = num2words(m, lang="ru", gender="f")
        return hour + " " + minutes + " " + units(m, ("минута", "минуты", "минут"))

    text = re.sub(r"(?<!\d)([01]?\d|2[0-3]):([0-5]\d)(?!\d)", time_words, text)
    text = re.sub(r"(?<!\d)(\d{1,6})\s*%", lambda m: m[1] + " " + units(
        int(m[1]), ("процент", "процента", "процентов")), text)
    text = re.sub(r"\d+", lambda m: num2words(int(m[0]), lang="ru") if len(m[0]) <= 12
                  else " ".join(num2words(int(x), lang="ru") for x in m[0]), text)
    for name, sound in (("ChatGPT", "чат джи пи ти"), ("Basalt", "Базальт"), ("Qwen", "Квен"),
                        ("Windows", "Виндоус"), ("Chrome", "Хром"), ("Telegram", "Телеграм"),
                        ("YouTube", "Ютуб"), ("GitHub", "Гитхаб"), ("Wi-Fi", "вай фай")):
        text = re.sub(r"\b" + re.escape(name) + r"\b", sound, text, flags=re.I)
    text = text.replace("**", "").replace("§", "параграф ").replace(" — ", ", ").replace("…", ".")
    if voice in ("baya", "kseniya", "xenia") or (
        voice in voices.IDS and voice.split(":")[1] not in voices.MALE
    ):
        text = re.sub(r"^(Я )?(Открыл|открыл|Нашёл|нашёл|Сделал|сделал|Понял|понял|Готов|готов)\b",
                      lambda m: (m[1] or "") + m[2].replace("шёл", "шл") + "а", text)
    return text.strip()


def synthesize(text, voice=DEFAULT):
    import numpy as np
    import re
    import textwrap
    import torch
    words = spoken(text, voice)
    if not re.search(r"[А-Яа-яЁёA-Za-z]", words):
        raise ValueError("Нет текста для озвучивания")
    parts = []
    external = voice in voices.IDS
    width = 85 if voice.startswith("f5:") else 155 if external else 420
    for block in re.split(r"\n+", words):
        for piece in textwrap.wrap(block, width=width):
            if external:
                parts.append(engine.generate(piece, voice))
                continue
            with torch.inference_mode():
                x = tts.apply_tts(text=piece, speaker=voice, sample_rate=RATE,
                                  put_accent=True, put_yo=True, put_stress_homo=True)
            parts.append((np.clip(x.numpy(), -1, 1) * 32767).astype("<i2").tobytes())
    return bytes(RATE // 5).join(parts)


def play_preview(pcm):
    import io
    import wave
    import winsound
    buffer = io.BytesIO()
    with wave.open(buffer, "wb") as output:
        output.setparams((1, 2, RATE, 0, "NONE", "NONE"))
        output.writeframes(pcm)
    winsound.PlaySound(buffer.getvalue(), winsound.SND_MEMORY | winsound.SND_NODEFAULT)


class Voice(BaseHTTPRequestHandler):
    timeout = 10

    def log_message(self, *args):
        pass

    def do_POST(self):
        if self.path not in ("/v1/audio/speech", "/preview", "/prepare") or not secrets.compare_digest(
            self.headers.get("Authorization", "").encode(), ("Bearer " + TOKEN).encode()
        ):
            return self.send_error(403)
        try:
            length = int(self.headers.get("Content-Length", 0))
            if not 0 < length <= 65536:
                return self.send_error(413)
            body = json.loads(self.rfile.read(length))
            text = PREVIEW if self.path != "/v1/audio/speech" else body["input"]
            voice = body.get("voice", DEFAULT)
            if not isinstance(voice, str) or (voice not in VOICES and voice not in voices.IDS):
                return self.send_error(400)
            if not isinstance(text, str) or not 0 < len(text) <= 4000:
                return self.send_error(400)
            if self.path == "/prepare":
                engine.select(voice)
                pcm = b""
            elif self.path == "/preview" and voice in voices.IDS:
                pcm = voices.preview_path(voice).read_bytes()
                if not pcm or len(pcm) % 2:
                    return self.send_error(503)
            else:
                if voice in VOICES and (not ready.wait(20) or tts is None):
                    return self.send_error(503)
                pcm = prompts.get((voice, text))
                if pcm is None:
                    pcm = synthesize(text, voice)
                    if text in PROMPTS:
                        prompts[(voice, text)] = pcm
        except Exception:
            return self.send_error(500)
        if self.path == "/preview":
            threading.Thread(target=play_preview, args=(pcm,), daemon=True).start()
            pcm = b""
        self.send_response(200)
        self.send_header("Content-Type", "audio/pcm")
        self.send_header("Content-Length", str(len(pcm)))
        self.end_headers()
        self.wfile.write(pcm)


def main():
    if sys.stderr is None:
        sys.stderr = sys.stdout = open(os.devnull, "w")
    with HTTPServer(("127.0.0.1", 0), Voice) as server, ExitStack() as cleanup:
        port = server.server_port
        cleanup.callback(engine.close)
        loader = threading.Thread(target=prepare)
        loader.start()
        cleanup.callback(loader.join)
        threading.Thread(target=server.serve_forever, daemon=True).start()
        cleanup.callback(server.shutdown)
        env = dict(os.environ, VERSAILLES_VOICE_TOKEN=TOKEN, VERSAILLES_VOICE_PORT=str(port))
        if (ROOT / "voices7" / "Scripts" / "python.exe").is_file() and (ROOT / "voices-onnx" / "Scripts" / "python.exe").is_file():
            env["VERSAILLES_VOICES"] = voices.catalog()
        app = ROOT / ("app-ru" if (ROOT / "app-ru" / "VersaillesBasalt.exe").is_file() else "app")
        args = [str(app / "VersaillesBasalt.exe"), "--basalt-local"]
        if "--check" in sys.argv or "--check-voice" in sys.argv:
            conn = http.client.HTTPConnection("127.0.0.1", port, timeout=30)
            conn.request("POST", "/v1/audio/speech", json.dumps({"input": "Открываю калькулятор."}),
                         {"Authorization": "Bearer " + TOKEN})
            result = conn.getresponse()
            data = result.read()
            print("Voice:", result.status, len(data), "bytes")
            if result.status != 200 or len(data) < 16000 or not any(data):
                return 24
            import base64
            import tempfile
            from basalt_probe import test_image
            folder = cleanup.enter_context(tempfile.TemporaryDirectory())
            picture = Path(folder) / "rectangle.png"
            picture.write_bytes(base64.b64decode(test_image().split(",")[1]))
            env["VERSAILLES_TEST_IMAGE"] = str(picture)
            args.append("--check-basalt")
            import numpy as np
            pcm = np.frombuffer(synthesize("Джарвис, открой калькулятор."), dtype="<i2")
            audio = np.interp(np.arange(0, len(pcm), RATE / 16000), np.arange(len(pcm)), pcm)
            fixture = Path(folder) / "synthetic.pcm"
            fixture.write_bytes(audio.astype("<i2").tobytes())
            test_env = dict(env, VERSAILLES_CHECK_PCM=str(fixture))
            status = subprocess.call(args, env=test_env, cwd=app, timeout=45)
            print("Russian voice command:", status)
            if status or "--check-voice" in sys.argv:
                return status
        else:
            args.append("--hands-free")
        return subprocess.call(args, env=env, cwd=app, timeout=150 if "--check" in sys.argv else None)


if __name__ == "__main__":
    try:
        sys.exit(main())
    except Exception:
        if "--check" in sys.argv or "--check-voice" in sys.argv:
            raise
        ctypes.windll.user32.MessageBoxW(None, "Проверьте папку сборки и голосовую модель.", "Versailles Basalt", 16)
