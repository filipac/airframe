#!/usr/bin/env python3
"""Synthesize and time the guided tour. All processing is local, with cached narration per shot."""
import argparse
import hashlib
import json
import math
from pathlib import Path
import re
import subprocess
import textwrap

import numpy as np
import soundfile as sf

HERE = Path(__file__).resolve().parent
FPS = 24
RATE = 24_000
BLOCK = RATE // FPS


def read_story(script):
    command = ["node", "-p", "JSON.stringify(require(" + json.dumps(str(script.resolve())) + "))"]
    return json.loads(subprocess.check_output(command, cwd=HERE))


def spoken(voice):
    for text, pronunciation in [
        ("AeroSpace", "aerospace"), ("Ghostty", "ghosty"),
        ("Herdr", "Herder"), ("JSON five", "Jason five"), ("TOML", "tommel"),
        ("GitHub", "Git hub"), ("M C P", "em see pee"), (" Y.", " why."),
        (" U ", " you "), (" H ", " aitch "), (" J ", " jay "), (" K ", " kay "),
        (" Z ", " zee "), (" R ", " ar "), (" W ", " double you "), (" C ", " see "),
        ("Option J", "Option jay"), ("Command K", "Command kay"),
    ]:
        voice = voice.replace(text, pronunciation)
    return voice


def record_all(story, options):
    directory = options.voice / "cache"
    directory.mkdir(exist_ok=True, parents=True)
    engine = None
    files = []
    for ident, _, beats in story:
        seconds = 0
        for action, label, voice, *extra in beats:
            words = (extra[0] if extra else {}).get("spoken", spoken(voice))
            speed = options.speed
            tag = hashlib.sha256(f"{words}|af_heart|{speed}|v1.0".encode()).hexdigest()[:16]
            path = directory / (tag + ".wav")
            if not path.exists():
                if engine is None:
                    from kokoro_onnx import Kokoro
                    engine = Kokoro(str(options.voice / "kokoro-v1.0.onnx"), str(options.voice / "voices-v1.0.bin"))
                data, rate = engine.create(words, voice="af_heart", lang="en-us", speed=speed)
                assert rate == RATE and np.isfinite(data).all() and len(data) > RATE / 2, label
                sf.write(path, data, rate, subtype="PCM_24")
            info = sf.info(path)
            if info.duration < len(voice.split()) / 5 or info.duration > len(voice.split()) / 1.2 + 1:
                print("Check timing:", label, path.name, round(info.duration, 2), flush=True)
            seconds += info.duration
            files.append(path)
        print(f"{ident:12} {len(beats):2} shots · {seconds:5.1f}s voice", flush=True)
    return iter(files)


def normalized(path):
    data, rate = sf.read(path, dtype="float32")
    assert rate == RATE
    # Keep a little natural breath on both sides, trim only the silence.
    idx = np.flatnonzero(np.abs(data) > 0.006)
    data = data[max(0, idx[0] - 1440):idx[-1] + 2400].copy()
    level = np.sqrt(np.mean(data ** 2))
    data *= min(.89 / np.max(np.abs(data)), .122 / max(.001, level))
    ramp = np.linspace(0, 1, 150)
    data[:150] *= ramp
    data[-150:] *= ramp[::-1]
    return data


def chunks(words):
    """Split captions near punctuation, limiting each cue to two lines."""
    text = words.split()
    best = {len(text): (0, [])}
    for i in reversed(range(len(text))):
        choices = []
        for j in range(i + 1, len(text) + 1):
            segment = " ".join(text[i:j])
            lines = textwrap.wrap(segment, 42, break_long_words=False)
            if len(lines) > 2:
                break
            end = 0 if j == len(text) or segment.endswith((".", "!", "?")) else (1 if segment.endswith(",") else 3)
            penalty = ((len(segment) - 62) / 30) ** 2 + end + (6 if len(segment) < 14 else 0)
            choices.append((penalty + best[j][0], [segment] + best[j][1]))
        best[i] = min(choices)
    return best[0][1]


def caption_times(text, waveform, offset):
    segments = chunks(text)
    weights = [sum(len(w)**.55 for w in s.split()) + int(s.endswith(".")) for s in segments]
    length = len(waveform)/RATE
    hop = RATE//100
    levels = (waveform[:len(waveform)//hop*hop].reshape(-1, hop) ** 2).mean(axis=-1)
    energy = np.convolve(levels, np.ones(7) / 7, "same")
    times = [0]
    for i in range(len(segments)-1):
        estimate = length*sum(weights[:i+1])/sum(weights)
        candidates = np.arange(max(int(times[-1]*100)+92, int(estimate*100)-67), min(len(energy)-84, int(estimate*100)+67))
        if candidates.size:
            cost = np.log(energy[candidates]+1e-6) + ((candidates-estimate*100)/27) ** 2
            estimate = candidates[np.argmin(cost)] / 100
        times.append(estimate)
    times.append(length + .18)
    for start, end, line in zip(times, times[1:], segments):
        split = textwrap.wrap(line, width=42)
        if len(split) == 2:
            for w in range(41, 20, -1):
                trial = textwrap.wrap(line, width=w)
                if len(trial) > 2:
                    break
                if abs(len(trial[0])-len(trial[1])) < abs(len(split[0])-len(split[1])):
                    split = trial
        yield dict(start=round(offset+start, 3), end=round(offset+end, 3), text="\n".join(split))


def clock(seconds):
    millis = round(seconds*1000)
    return f"{millis//3600000:02}:{millis//60000%60:02}:{millis//1000%60:02}.{millis%1000:03}"


def commands(text):
    return [dict(id=unit.partition("=")[0], value=unit.partition("=")[2] or None) for unit in text.split()]


def compose(story, files, out):
    shots, chapters, captions, cues = [], [], [], []
    frame = 0
    with sf.SoundFile(out / "narration.wav", "w", RATE, 1, subtype="PCM_24") as wav:
        for index, (ident, title, beats) in enumerate(story):
            chapters.append(dict(id=ident, title=title, start=round(frame/FPS, 3)))
            for n, (actions, label, voice, *extra) in enumerate(beats):
                opts = extra[0] if extra else {}
                path = next(files)
                data = normalized(path)
                start = frame/FPS
                lead = 28 if ident == "open" else (20 if not n else 9)
                tail = 99 if ident == "end" else (21 if n+1 == len(beats) else 12)
                frames = lead + math.ceil(len(data)/BLOCK) + tail
                wave = np.pad(data, (lead*BLOCK, (frames-lead)*BLOCK - len(data)))
                wav.write(wave)
                captions.extend(caption_times(voice, data, start + lead/FPS))
                if not n:
                    cues.append(dict(time=start+.2, type="chapter", gain=.8))
                acts = commands(actions)
                for j, action in enumerate(acts):
                    part = .085 + .575*j/(len(acts)-1) if len(acts)>1 else .185
                    if opts.get("timing"):
                        part = opts["timing"][j]
                    delay = lead/FPS + part*len(data)/RATE
                    if opts.get("drag") and j==len(acts)-1:
                        delay = max(delay, 1.72)
                    action["frame"] = round(delay * FPS)
                    cues.append(dict(time=round(start+delay, 3), type="swoosh" if opts.get("drag") else "tap",
                                     gain=.65, pan=.12 if j%2==0 else -.12))
                shots.append(dict(chapter=ident, chapterTitle=title, index=index, ordinal=n, count=len(beats),
                                  label=label, voice=voice, start=frame, frames=frames, audio=path.name, lead=lead,
                                  actions=acts, before=commands(opts.get("before", "")), options=opts))
                frame += frames
    assert all(c["start"] < c["end"] <= d["start"] for c, d in zip(captions, captions[1:]))
    return dict(fps=FPS, duration=frame/FPS, frames=frame, chapters=chapters, shots=shots, cues=captions, sounds=cues)

def export(timeline, out, title):
    def write(name, text):
        (out/name).write_text(text, encoding="utf-8")
    write("timeline.json", json.dumps(timeline, indent=2, ensure_ascii=False))
    write("sfx.json", json.dumps(timeline["sounds"]))
    chapters = timeline["chapters"]
    metadata = [";FFMETADATA1", f"title={title}", "artist=Airframe", "genre=Tutorial",
                "comment=Illustrated walkthrough of Airframe for macOS. Simulated windows and synthetic narration."]
    transcript = [f"# {title}", "", "This illustrated tour uses a simulated desktop and the bundled Airframe shortcuts.", ""]
    for i, c in enumerate(chapters):
        end = chapters[i+1]["start"] if i+1 < len(chapters) else timeline["duration"]
        metadata.extend(["[CHAPTER]", "TIMEBASE=1/1000", f"START={round(c['start']*1000)}", f"END={round(end*1000)}", f"title={c['title']}"])
        transcript.extend([f"## {clock(c['start'])[3:8]} · {c['title']}", ""])
        for shot in (s for s in timeline["shots"] if s["chapter"] == c["id"]):
            transcript.extend([shot["voice"], ""])
    write("chapters.txt", "\n".join(metadata)+"\n")
    write("transcript.md", "\n".join(transcript))
    srt, vtt = [], ["WEBVTT", ""]
    for i, c in enumerate(timeline["cues"]):
        timing = f"{clock(c['start'])} --> {clock(c['end'])}"
        srt.extend([str(i+1), timing.replace(".", ","), c["text"], ""])
        vtt.extend([timing, c["text"], ""])
    write("airframe.vtt", "\n".join(vtt))
    write("english.srt", "\n".join(srt))
    data = {k: timeline[k] for k in ("chapters", "duration", "cues")}
    write("film-data.js", "// Generated by scripts/tour/narrate.py for offline playback.\nwindow.AirframeFilm = " +
          json.dumps(data, ensure_ascii=False, indent=2) + ";\n")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    default = HERE.parent.parent / ".build" / "tour-play"
    parser.add_argument("--out", type=Path, default=default / "full")
    parser.add_argument("--story", type=Path, default=HERE / "story.cjs")
    parser.add_argument("--voice", type=Path, default=default / "voice")
    parser.add_argument("--speed", type=float, default=1.02)
    parser.add_argument("--title", default="Airframe · The complete tour")
    args = parser.parse_args()
    args.out.mkdir(exist_ok=True, parents=True)
    story = read_story(args.story)
    timeline = compose(story, record_all(story, args), args.out)
    export(timeline, args.out, args.title)
    print(f"{clock(timeline['duration'])} · {len(timeline['shots'])} shots · {len(timeline['cues'])} captions")


if __name__ == "__main__":
    main()
