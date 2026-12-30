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
        raise RuntimeError("Проверьте установку Silero 5.5")
    root = Path(tempfile.gettempdir()) / "VersaillesSileroBench"
    root.mkdir(exist_ok=True)
    for i, phrase in enumerate(COMMANDS):
        style = voice.VOICES[i % len(voice.VOICES)]
        pcm = np.frombuffer(voice.synthesize(phrase, style), dtype="<i2")
        audio = np.interp(np.arange(0, len(pcm), voice.RATE / 16000), np.arange(len(pcm)), pcm)
        (root / f"hold{i}.pcm").write_bytes(audio.astype("<i2").tobytes())


if __name__ == "__main__":
    main()
