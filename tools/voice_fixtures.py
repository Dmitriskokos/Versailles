"""Create synthetic Russian test inputs only. Run with the local voice environment."""
from pathlib import Path
import os
import tempfile

import numpy as np

import versailles_voice as voice


COMMANDS = (
    "Джарвис, пожалуйста, открой блокнот.",
    "Джарвис, включи звук.",
    "Джарвис, прокрути вниз.",
    "Джарвис, запусти калькулятор.",
    "Джарвис, сделай тише.",
    "Джарвис, открой проводник.",
    "Джарвис, открой новую вкладку.",
    "Джарвис, сделай громче.",
    "Джарвис, открой блокнот.",
    "Джарвис, запусти телеграм.",
)


def main():
    voice.ROOT = Path(os.environ["LOCALAPPDATA"]) / "VersaillesBasalt"
    voice.prepare()
    if voice.tts is None:
        raise RuntimeError("Проверьте установку Supertonic 3")
    root = Path(tempfile.gettempdir()) / "VersaillesFixtureBench"
    root.mkdir(exist_ok=True)
    for i, phrase in enumerate(COMMANDS):
        style = ("M" if i % 2 == 0 else "F") + str(i // 2 + 1)
        pcm = np.frombuffer(voice.synthesize(phrase, style), dtype="<i2")
        audio = np.interp(np.arange(0, len(pcm), 44100 / 16000), np.arange(len(pcm)), pcm)
        (root / f"hold{i}.pcm").write_bytes(audio.astype("<i2").tobytes())


if __name__ == "__main__":
    main()
