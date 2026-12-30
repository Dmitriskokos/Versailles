"""Manual local integration check. Only synthetic phrases, no microphone or playback."""
import http.client
from contextlib import closing
import json
import threading
import time
import wave

import versailles_voice as service
from voice_catalog import PROFILES, ROOT, preview_path


def request(server, path, voice):
    with closing(http.client.HTTPConnection("127.0.0.1", server.server_port, timeout=110)) as conn:
        conn.request("POST", path, json.dumps({"voice": voice, "input": "Доброе утро! Чем я могу вам помочь?"}),
                     {"Authorization": "Bearer " + service.TOKEN})
        response = conn.getresponse()
        if response.status != 200:
            raise RuntimeError(f"{voice} HTTP {response.status}")
        return response.read()


def main():
    out = ROOT / "preview"
    out.mkdir(exist_ok=True)
    with service.HTTPServer(("127.0.0.1", 0), service.Voice) as server:
        threading.Thread(target=server.serve_forever, daemon=True).start()
        try:
            for key, (_, _, profiles) in PROFILES.items():
                for variant in profiles:
                    preview = preview_path(key + ":" + variant)
                    if not preview.exists() or preview.stat().st_size < 12000:
                        raise RuntimeError(key + ":" + variant)
                voice = key + ":" + next(iter(profiles))
                request(server, "/prepare", voice)
                start = time.monotonic()
                data = request(server, "/v1/audio/speech", voice)
                if len(data) < 12000 or len(data) % 2 or not any(data):
                    raise RuntimeError(voice)
                print(key, round(time.monotonic() - start, 2), round(len(data) / 48000, 2), flush=True)
                with wave.open(str(out / (key + "-ru.wav")), "wb") as w:
                    w.setparams((1, 2, 24000, 0, "NONE", "NONE"))
                    w.writeframes(data)
        finally:
            server.shutdown()
            service.engine.close()


if __name__ == "__main__":
    main()
