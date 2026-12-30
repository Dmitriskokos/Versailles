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

ROOT = Path(__file__).resolve().parent
TOKEN = secrets.token_hex(32)
ready = threading.Event()
# Only these built-in prompts are cached. Never retain arbitrary replies or screen text.
PROMPTS = ("Готово.", "Открыл.", "Слушаю.", "Слышу вас.", "Пожалуйста.", "Чем могу помочь?", "Здравствуйте.")
prompts = {}


def prepare():
    global tts, style
    try:
        from supertonic import TTS
        tts = TTS(model_dir=ROOT / "model", auto_download=False, intra_op_num_threads=6)
        style = tts.get_voice_style("M2")
        if tts.sample_rate != 44100:
            raise ValueError("sample rate")
        for phrase in PROMPTS:
            prompts[("M2", phrase)] = synthesize(phrase)
    except Exception:
        tts = None
    finally:
        ready.set()


def synthesize(text, voice="M2"):
    import numpy as np
    selected = style if voice == "M2" else tts.get_voice_style(voice)
    samples, _ = tts.synthesize(text, selected, total_steps=5, speed=1.08, lang="ru")
    return (np.clip(samples, -1, 1) * 32767).astype("<i2").tobytes()


class Voice(BaseHTTPRequestHandler):
    timeout = 10

    def log_message(self, *args):
        pass

    def do_POST(self):
        if self.path != "/v1/audio/speech" or not secrets.compare_digest(
            self.headers.get("Authorization", "").encode(), ("Bearer " + TOKEN).encode()
        ):
            return self.send_error(403)
        try:
            length = int(self.headers.get("Content-Length", 0))
            if not 0 < length <= 65536:
                return self.send_error(413)
            body = json.loads(self.rfile.read(length))
            text = body["input"]
            voice = body.get("voice", "M2")
            if voice not in {f"{s}{n}" for s in "MF" for n in range(1, 6)}:
                return self.send_error(400)
            if not isinstance(text, str) or not 0 < len(text) <= 4000:
                return self.send_error(400)
            if not ready.wait(20) or tts is None:
                return self.send_error(503)
            pcm = prompts.get((voice, text))
            if pcm is None:
                pcm = synthesize(text, voice)
                if text in PROMPTS:
                    prompts[(voice, text)] = pcm
        except Exception:
            return self.send_error(500)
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
        loader = threading.Thread(target=prepare)
        loader.start()
        cleanup.callback(loader.join)
        threading.Thread(target=server.serve_forever, daemon=True).start()
        cleanup.callback(server.shutdown)
        env = dict(os.environ, VERSAILLES_VOICE_TOKEN=TOKEN, VERSAILLES_VOICE_PORT=str(port))
        app = ROOT / ("app-ru" if (ROOT / "app-ru" / "VersaillesBasalt.exe").is_file() else "app")
        args = [str(app / "VersaillesBasalt.exe"), "--basalt-local"]
        if "--check" in sys.argv:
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
            audio = np.interp(np.arange(0, len(pcm), 44100 / 16000), np.arange(len(pcm)), pcm)
            fixture = Path(folder) / "synthetic.pcm"
            fixture.write_bytes(audio.astype("<i2").tobytes())
            test_env = dict(env, VERSAILLES_CHECK_PCM=str(fixture))
            status = subprocess.call(args, env=test_env, cwd=app, timeout=45)
            print("Russian voice command:", status)
            if status:
                return status
        else:
            args.append("--hands-free")
        return subprocess.call(args, env=env, cwd=app)


if __name__ == "__main__":
    try:
        sys.exit(main())
    except Exception:
        if "--check" in sys.argv:
            raise
        ctypes.windll.user32.MessageBoxW(None, "Проверьте папку сборки и голосовую модель.", "Versailles Basalt", 16)
