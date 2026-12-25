"""Record Aura's voice cue clips with Kokoro (Apache-2.0), on a Mac, once per wording change.

The phrases are in clips.json, written by StrandAnalytics' VoiceCuesTests (VOICE_CUES_WRITE=1), so the app
and the recordings never disagree. Each clip is trimmed of its silence and saved as small AAC; the app's
speaker adds the breaths between clips itself.

  pip install kokoro-onnx soundfile   (in a venv)
  model files: github.com/thewh1teagle/kokoro-onnx/releases/tag/model-files-v1.0
  python render.py <kokoro-v1.0.int8.onnx> <voices-v1.0.bin> <out dir> af_heart am_michael
"""
import json
import os
import subprocess
import sys
import tempfile

import numpy as np
import soundfile as sf
from kokoro_onnx import Kokoro

HERE = os.path.dirname(os.path.abspath(__file__))
PAD = 0.02  # seconds of silence kept at each end


def trim(audio, sr, threshold=0.012):
    loud = np.where(np.abs(audio) > threshold)[0]
    if len(loud) == 0:
        return audio
    pad = int(PAD * sr)
    return audio[max(0, loud[0] - pad): min(len(audio), loud[-1] + pad)]


def main():
    model, voices, out = sys.argv[1:4]
    names = sys.argv[4:]
    clips = json.load(open(os.path.join(HERE, "clips.json")))
    kokoro = Kokoro(model, voices)
    for name in names:
        folder = os.path.join(out, name)
        os.makedirs(folder, exist_ok=True)
        lang = "en-us" if name[0] == "a" else "en-gb"
        with tempfile.TemporaryDirectory() as tmp:
            for i, clip in enumerate(clips):
                target = os.path.join(folder, clip["id"] + ".m4a")
                if os.path.exists(target):  # only new wording is recorded; old clips stay byte for byte
                    continue
                audio, sr = kokoro.create(clip["text"], voice=name, speed=1.0, lang=lang)
                wav = os.path.join(tmp, "c.wav")
                sf.write(wav, trim(audio, sr), sr)
                subprocess.run(["afconvert", "-f", "m4af", "-d", "aac", "-b", "32000", "-c", "1",
                                wav, target], check=True)
                if i % 100 == 0:
                    print(name, i, "/", len(clips), flush=True)
        print(name, "done")


if __name__ == "__main__":
    main()
