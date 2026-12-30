"""One isolated local voice engine. Keep only the selected engine in memory."""
import base64
import json
import os
from pathlib import Path
import sys

ROOT = Path(os.environ["LOCALAPPDATA"]) / "VersaillesBasalt"
MODELS = ROOT / "speech-models"
os.environ.update(HF_HUB_OFFLINE="1", HF_HUB_DISABLE_TELEMETRY="1", TRANSFORMERS_OFFLINE="1",
                  HF_HUB_CACHE=str(MODELS / "cache"), HF_HOME=str(MODELS / "hf"),
                  TORCH_FORCE_WEIGHTS_ONLY_LOAD="1", OMP_NUM_THREADS="6", MKL_NUM_THREADS="6",
                  OPENBLAS_NUM_THREADS="1", WANDB_MODE="disabled", TOKENIZERS_PARALLELISM="false")
import numpy as np


def engine(key):
    path = MODELS / key
    sys.path.insert(0, str(path))
    if key == "blue":
        from blue_onnx import BlueTTS
        model = BlueTTS(onnx_dir=str(path / "onnx"), style_json=str(path / "voices" / "maya.json"))
        from blue_onnx.style import style_from_payload
        def say(text, voice):
            style = style_from_payload(json.loads((path / "voices" / (voice + ".json")).read_text(encoding="utf-8")))
            return model.synthesize(text, lang="ru", seed=42, style=style)
        return say
    if key == "kitten":
        from kittenml import KittenTTS
        model = KittenTTS(str(path))
        return lambda text, voice: (model.generate(text, voice=voice.capitalize(), language="ru"), 24000)
    if key == "mat":
        from inference_onnx import MatchaRuOnnxTTS
        model = MatchaRuOnnxTTS(path / "onnx", threads=6)
        return lambda text, voice: (model.synthesize(text, speaker=voice.split("-")[0], style=voice.split("-")[1],
                                              solver="euler", steps=8), model.sample_rate)

    import torch
    torch.set_num_threads(6)
    torch.set_grad_enabled(False)
    if key == "xvibe":
        from xvibe_pocket_tts import RussianTTS
        model = RussianTTS(auto_accent=False)
        return lambda text, voice: (model.generate(text, voice=voice, seed=42).cpu().numpy(), 24000)
    if key == "dialog":
        from tts import DialogsTTS
        model = DialogsTTS()

        def say(text, voice):
            speaker, emotion = map(int, voice.split("-"))
            sr, data, _ = model.synthesize(text, speaker_id=speaker, emotion_id=emotion, auto_stress=False)
            return data.astype(np.float32) / 32768, sr

        return say
    if key == "mat3":
        from infer import MatTTSv3Synthesizer
        weights = path / "weights"
        model = MatTTSv3Synthesizer(weights / "bf16.safetensors", path / "config.json",
                                   voice_prior=weights / "voice_prior_gmm.npz",
                                   vocos_weights=weights / "vocos_ru.safetensors",
                                   device="cpu", use_runorm=False, use_ruaccent=False)
        return lambda text, voice: (model.synthesize(
            text, voice_seed=5005, gender="male" if voice == "male" else "female",
            style="cheerful" if voice == "happy" else "calm",
            emotion="happy" if voice == "happy" else "neutral", n_candidates=1)[0], 24000)
    if key == "f5":
        from f5_tts.model import DiT, CFM
        from safetensors.torch import load_file
        from vocos import Vocos
        import soundfile as sf
        vocab = {c: i for i, c in enumerate((path / "vocab.txt").read_text(encoding="utf-8").splitlines())}
        net = DiT(dim=1024, depth=22, heads=16, ff_mult=2, text_dim=512,
                  conv_layers=4, text_num_embeds=2545, mel_dim=100)
        model = CFM(transformer=net, vocab_char_map=vocab, odeint_kwargs={"method": "euler"})
        weights = load_file(str(path / "model.safetensors"))
        for k in ("step", "initted", "mel_spec.mel_stft.mel_scale.fb", "mel_spec.mel_stft.spectrogram.window"):
            weights.pop(k, None)
        model.load_state_dict(weights)
        del weights
        model.eval()
        decoder = Vocos.from_hparams(str(MODELS / "vocos" / "config.yaml"))
        decoder.load_state_dict(torch.load(MODELS / "vocos" / "pytorch_model.bin",
                                           weights_only=True, map_location="cpu"))
        decoder.eval()
        wave, sr = sf.read(path / "reference.wav", dtype="float32")
        ref = (path / "reference.txt").read_text(encoding="utf-8").strip() + " "
        if sr != 24000 or wave.ndim != 1 or not 72000 <= len(wave) <= 240000:
            raise ValueError("reference")
        cond = torch.from_numpy(wave)[None, :]
        cond = cond * (0.1 / cond.square().mean().sqrt().clamp_min(0.001))
        start = len(wave) // 256

        def say(text, voice):
            duration = start + max(90, int(start * (len(text) + 2) / len(ref)))
            samples, _ = model.sample(cond=cond, text=[ref + text], duration=duration, steps=12,
                                      cfg_strength=2.0, sway_sampling_coef=-1.0, seed=42)
            return decoder.decode(samples[:, start:, :].transpose(1, 2))[0].cpu().numpy(), 24000

        return say
    raise ValueError("engine")


def pcm(data, rate):
    x = np.array(data, dtype=np.float32, copy=True).reshape(-1)
    if not 0.08 * rate <= len(x) < 120 * rate or not np.isfinite(x).all() or np.max(np.abs(x)) < 0.001:
        raise ValueError("audio")
    if rate != 24000:
        from scipy.signal import resample_poly
        x = resample_poly(x, 24000, rate)
    x *= min(0.95 / np.max(np.abs(x)), 0.115 / max(float(np.sqrt(np.mean(x*x))), 0.001), 4)
    return (np.clip(x, -1, 1) * 32767).astype("<i2").tobytes()


if __name__ == "__main__":
    output = os.fdopen(os.dup(sys.stdout.fileno()), "wb")
    os.dup2(sys.stderr.fileno(), sys.stdout.fileno())
    sys.stdout = sys.stderr
    run = engine(sys.argv[1])
    for line in sys.stdin.buffer:
        try:
            audio = pcm(*run(*json.loads(line)))
            output.write(base64.b64encode(audio) + b"\n")
        except Exception:
            output.write(b"error\n")
        output.flush()
