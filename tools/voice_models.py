"""Fetch optional models for a local Windows speech service. No credentials needed."""
import concurrent.futures, hashlib, json, os, subprocess, sys, time, urllib.request
from pathlib import Path
BASE = Path(os.environ["LOCALAPPDATA"]) / "VersaillesBasalt" / "speech-models"
REPOS = {
    "blue": "notmax123/BlueV3-onnx",
    "mat": "matreek/mat-tts-v1",
    "mat3": "matreek/mat-tts-v3",
    "dialog": "frappuccino/dialogs-ru-vits2",
    "f5": "Andreevai/f5-tts-russian-emotional",
    "kitten": "KittenML/kitten-tts-2-mini",
    "xvibe": "genvoice/xVibePocketTTS",
    "vocos": "charactr/vocos-mel-24khz"
}
REVISIONS = {
    "blue": "e9fbcd90b01e0f265c176ce00533bb14fc329944",
    "mat": "6bfc8ae1ae29789fd635fb31f4409809029a398a",
    "mat3": "221edba97e34718eef57f7ed257f6c8002f7acfe",
    "dialog": "72b3253b8e3dabc75fcaf1efcce1b83c2b4c52bb",
    "f5": "198178f5c02f107379945d60120c52c21595eab0",
    "kitten": "8e89ae2a718ee4bb893c67d67657e520e6112faf",
    "xvibe": "ac4f9f11eb4a110964c75a1e6f4104005455ac18",
    "vocos": "0feb3fdd929bcd6649e0e7c5a688cf7dd012ef21"
}
def wanted(k, f):
    if f in ("README.md", "config.json", "LICENSE", "requirements.txt"): return True
    if k == "vocos": return f in ("config.yaml", "pytorch_model.bin")
    if k == 'blue': return f.startswith(('onnx/', 'voices/', 'frontend/polyg2p_data/', 'LICENSE','frontend/requirements')) or f.endswith('win_amd64.whl')
    if k == 'kitten': return f in ('voices_ru.npz','vocab.json','kitten_tts_2_mini.onnx')
    if k == 'mat': return f in ('inference_onnx.py','onnx/stress.tsv','onnx/voice.json','onnx/encoder_int8.onnx','onnx/flow_int8.onnx','onnx/vocos.onnx')
    if k == 'mat3': return f.endswith('.py') or f in ('weights/bf16.safetensors','weights/vocos_ru.safetensors','weights/voice_prior_gmm.npz')
    if k == 'dialog': return f.endswith(('.py','.pth'))
    if k == 'xvibe': return f.endswith(('.yaml','.safetensors','.model','.vocab','.json'))
    if k == 'f5': return f in ('model.safetensors','vocab.txt')
def valid(file, item):
    if not file.is_file() or file.stat().st_size != item['size']: return False
    if 'lfs' in item:
        with file.open('rb') as s: return hashlib.file_digest(s, 'sha256').hexdigest() == item['lfs']['sha256']
    data = file.read_bytes()
    return hashlib.sha1(f'blob {len(data)}\0'.encode()+data).hexdigest() == item['blobId']
def download(spec):
    k,sha,item=spec
    f=item['rfilename']
    dest=BASE/k/f
    if not dest.resolve().is_relative_to((BASE/k).resolve()):
        raise ValueError(f)
    if valid(dest,item): return
    dest.parent.mkdir(parents=True,exist_ok=True)
    url=f'https://huggingface.co/{REPOS[k]}/resolve/{sha}/{f}'
    tmp=dest.with_name(dest.name+'.part')
    for i in range(3):
        cmd=['curl.exe','-fsSL','--connect-timeout','15','--speed-time','45','--speed-limit','1024','--proto','=https','-o',str(tmp),url+('?download=true' if i==1 else '')]
        if not subprocess.call(cmd) and valid(tmp,item):
            tmp.replace(dest)
            if item['size']>10000000: print(k,f,'OK',flush=True)
            return
        time.sleep(1+i)
    raise RuntimeError(f'Failed {k}/{f}')


def reference():
    import wave
    import versailles_voice as voice
    voice.ROOT = BASE.parent
    voice.prepare()
    phrase = "Хорошо, я вас слушаю. Давайте проверим расписание на сегодня."
    with wave.open(str(BASE / "f5" / "reference.wav"), "wb") as out:
        out.setparams((1, 2, 24000, 0, "NONE", "NONE"))
        out.writeframes(voice.synthesize(phrase, "baya"))
    (BASE / "f5" / "reference.txt").write_text(phrase, encoding="utf-8")


if __name__ == '__main__':
    jobs=[]
    for k in sys.argv[1:] or REPOS:
        url=f"https://huggingface.co/api/models/{REPOS[k]}/revision/{REVISIONS[k]}?blobs=true"
        with urllib.request.urlopen(url, timeout=40) as response:
            j=json.load(response)
        if j["sha"] != REVISIONS[k]: raise ValueError(k)
        jobs.extend((k,j['sha'],i) for i in j['siblings'] if wanted(k,i['rfilename']))
    with concurrent.futures.ThreadPoolExecutor(7) as pool:
        tasks=[pool.submit(download,x) for x in sorted(jobs,key=lambda x:x[2]['size'])]
        for f in concurrent.futures.as_completed(tasks):
            if f.exception():print(f.exception(),flush=True)
    if any(f.exception() for f in tasks):sys.exit(1)
    if not sys.argv[1:] or 'xvibe' in sys.argv:
        cache=BASE / 'cache' / 'models--genvoice--xVibePocketTTS'
        snapshot=cache/'snapshots'/REVISIONS['xvibe']
        for folder in ('voices','model'):
            (snapshot/folder).mkdir(parents=True,exist_ok=True)
            for src in (BASE/'xvibe'/folder).iterdir():
                target=snapshot/folder/src.name
                if not target.exists(): target.hardlink_to(src)
        (cache/'refs').mkdir(parents=True,exist_ok=True)
        (cache/'refs'/'v0.1.0').write_text(REVISIONS['xvibe'], encoding='ascii')
    if not sys.argv[1:] or 'f5' in sys.argv:
        reference()
