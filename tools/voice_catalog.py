"""Local voice profiles. Identifiers are persisted by the desktop app."""
import base64
import json
import os
from pathlib import Path
import subprocess
import sys
import threading
import time

ROOT = Path(os.environ["LOCALAPPDATA"]) / "VersaillesBasalt"
PREVIEW = "Слышу вас. Открыть календарь на завтра?"
PROFILES = {
    "blue": ("Blue TTS V3", "Быстрая озвучка. Иногда ошибается в ударениях.", {
        "maya": "Майя", "noa": "Ноа", "adam": "Адам"}),
    "mat": ("Mat TTS V1", "Четыре голоса и варианты с разной интонацией.", {
        "sveta-neutral": "Света", "masha-happy": "Маша · радостно", "dima-neutral": "Дима",
        "ruslan-neutral": "Руслан", "sveta-whisper": "Света · шёпотом"}),
    "xvibe": ("xVibePocketTTS", "Три готовых голоса. Иногда сокращает окончания слов.", {
        "female_silky": "Женский · мягкий", "male_deep": "Мужской · низкий",
        "male_authoritative": "Мужской · уверенный"}),
    "kitten": ("Kitten TTS 2 Mini", "Русские голоса многоязычной модели.", {
        "anastasia": "Анастасия", "natasha": "Наташа", "dmitri": "Дмитрий", "ivan": "Иван"}),
    "mat3": ("Mat TTS V3", "Выразительная речь. Подготовка ответа занимает несколько секунд.", {
        "calm": "Женский · спокойно", "happy": "Женский · радостно", "male": "Мужской · спокойно"}),
    "dialog": ("Dialogs-RU", "Разговорная озвучка с выбором эмоции.", {
        "0-0": "Маша", "1-0": "Света", "2-0": "Дима", "0-1": "Маша · радостно",
        "1-2": "Света · с удивлением", "2-7": "Дима · шёпотом"}),
    "f5": ("F5 Russian Emotional", "Медленная модель. Для образца использован синтезированный голос.", {
        "baya": "Бая · образец Silero"}),
}
IDS = {f"{key}:{variant}" for key, (_, _, variants) in PROFILES.items() for variant in variants}
MALE = {"adam", "dima-neutral", "ruslan-neutral", "male_deep", "male_authoritative", "dmitri",
        "ivan", "male", "2-0", "2-7"}


def catalog():
    return json.dumps([dict(id=k, title=title, hint=hint,
                            voices=[dict(id=k + ":" + v, title=name) for v, name in variants.items()])
                       for k, (title, hint, variants) in PROFILES.items()], ensure_ascii=False)


def preview_path(voice):
    if voice not in IDS:
        raise ValueError("voice")
    return ROOT / "speech-models" / "samples" / (voice.replace(":", "_") + ".pcm")


class Engine:
    """Called serially by the loopback HTTP server. No user text in arguments or files."""
    def __init__(self):
        self.process = None
        self.key = None

    def close(self):
        proc, self.process = self.process, None
        self.key = None
        if proc is not None:
            proc.stdin.close()
            if proc.poll() is None:
                proc.kill()
            proc.wait()
            proc.stdout.close()

    def select(self, voice):
        if voice not in IDS:
            self.close()
            return
        key = voice.split(":")[0]
        if self.key == key and self.process.poll() is None:
            return
        self.close()
        environment = "voices-onnx" if key in ("blue", "kitten", "mat") else "voices7"
        exe = ROOT / environment / "Scripts" / "python.exe"
        script = Path(__file__).with_name("voice_worker.py")
        env = {k: v for k, v in os.environ.items() if not k.startswith("VERSAILLES_")}
        self.process = subprocess.Popen(
            [str(exe), "-I", "-B", "-X", "utf8", str(script), key], env=env,
            stdin=subprocess.PIPE, stdout=subprocess.PIPE, stderr=subprocess.DEVNULL,
            creationflags=subprocess.CREATE_NO_WINDOW)
        self.key = key

    def generate(self, text, voice):
        if voice not in IDS:
            raise ValueError("voice")
        self.select(voice)
        proc = self.process
        timeout = threading.Timer(85, proc.kill)
        timeout.daemon = True
        timeout.start()
        try:
            msg = json.dumps([text, voice.split(":")[1]]).encode("ascii")
            proc.stdin.write(msg + b"\n")
            proc.stdin.flush()
            line = proc.stdout.readline(8_000_000)
            if not line.endswith(b"\n") or line == b"error\n":
                raise RuntimeError("Сбой синтеза")
            data = base64.b64decode(line.rstrip(), validate=True)
            if not data or len(data) % 2:
                raise RuntimeError("Ошибка формата звука")
            return data
        except Exception:
            self.close()
            raise
        finally:
            timeout.cancel()


def samples(keys):
    worker = Engine()
    try:
        for key in keys or PROFILES:
            for v in PROFILES[key][2]:
                voice = key + ":" + v
                start = time.monotonic()
                data = worker.generate(PREVIEW, voice)
                target = preview_path(voice)
                target.parent.mkdir(exist_ok=True, parents=True)
                target.write_bytes(data)
                print(voice, round(time.monotonic() - start, 2), round(len(data) / 48000, 2), flush=True)
    finally:
        worker.close()


if __name__ == "__main__":
    samples(sys.argv[1:])
