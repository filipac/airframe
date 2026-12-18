#!/usr/bin/env python3
"""Mix, assemble and verify the movie. Keep the master in the build folder."""
import argparse
import hashlib
import json
import os
from pathlib import Path
import shutil
import subprocess

HERE = Path(__file__).resolve().parent
PROJECT = HERE.parent.parent
WEB = PROJECT / "docs/tour"
LIMIT = 96_000_000


def run(cmd, **kwargs):
    return subprocess.run(cmd, check=True, **kwargs)


def ff(*args, **kwargs):
    return run(["ffmpeg", "-hide_banner", "-nostats", "-y", *map(str, args)], **kwargs)


def mix(directory, duration):
    recipe = (directory/"sfx.json").read_bytes() + (HERE/"audio/score.mjs").read_bytes() + str(duration).encode()
    digest = hashlib.sha256(recipe).hexdigest()
    score = directory/"score.wav"
    fingerprint = directory/"score.sha256"
    if not score.exists() or not fingerprint.exists() or fingerprint.read_text() != digest:
        run(["node", HERE/"audio/score.mjs", "--duration", str(duration), "--output", score,
             "--cues", directory/"sfx.json"])
        fingerprint.write_text(digest)
    # Gentle compression on narration, with extra room for music before and after the voice.
    inputs = ["-i", directory/"narration.wav", "-i", score]
    graph = ("[0:a]aresample=48000,highpass=f=70,acompressor=threshold=0.18:ratio=2.1:"
             "attack=11:release=110:makeup=1.4,pan=stereo|c0=c0|c1=c0[voice];"
             f"[1:a]volume='0.53+0.33*max(0,1-t)+0.4*clip((t-{duration-4.1})/1.2,0,1)':eval=frame[score];"
             "[voice][score]amix=inputs=2:duration=first:normalize=0,alimiter=limit=0.83:level=false:latency=true")
    first = ff(*inputs, "-filter_complex", graph+",ebur128=peak=true:framelog=verbose", "-f", "null", "-",
               stderr=subprocess.PIPE, text=True)
    stats = first.stderr.rsplit("Summary:", 1)[-1]
    print(stats, flush=True)
    level = float(stats.split("I:")[1].split()[0])
    gain = -16.3-level
    audio = directory/"soundtrack.m4a"
    ff("-loglevel", "error", *inputs, "-filter_complex",
       graph+f",volume={gain:.2f}dB,alimiter=limit=0.8:level=false:latency=true",
       "-c:a", "aac", "-b:a", "128k", "-ar", "48000", audio)
    return audio


def probe(file):
    return json.loads(subprocess.check_output(["ffprobe", "-v", "error", "-show_format", "-show_streams",
                                              "-show_chapters", "-of", "json", file]))


def verify(file, timeline):
    meta = probe(file)
    videos = [x for x in meta["streams"] if x["codec_type"] == "video"]
    audio = [x for x in meta["streams"] if x["codec_type"] == "audio"]
    subs = [x for x in meta["streams"] if x["codec_type"] == "subtitle"]
    assert len(videos) == len(audio) == len(subs) == 1
    v, a, s = videos[0], audio[0], subs[0]
    assert v["codec_name"]=="h264" and a["codec_name"]=="aac" and s["codec_name"]=="mov_text"
    assert int(v["nb_frames"]) == timeline["frames"]
    assert abs(float(v["duration"])-timeline["duration"]) < .05
    assert abs(float(v["duration"])-float(a["duration"])) < .05
    assert len(meta["chapters"]) == len(timeline["chapters"])
    for chapter, expected in zip(meta["chapters"], timeline["chapters"]):
        assert abs(float(chapter["start_time"])-expected["start"]) < .002
        assert chapter["tags"]["title"] == expected["title"]
    # Decode every video and audio packet. Check captions after their MP4 conversion.
    ff("-v", "error", "-xerror", "-i", file, "-map", "0:v:0", "-map", "0:a:0", "-f", "null", "-")
    srt = ff("-v", "error", "-i", file, "-map", "0:s:0", "-f", "srt", "-", stdout=subprocess.PIPE, text=True)
    assert srt.stdout.count(" --> ") == len(timeline["cues"])
    print(f"{file.name} · {v['width']}×{v['height']} · {v['nb_frames']} frames · {file.stat().st_size/1e6:.2f} MB", flush=True)


def combine(directory, file, video, audio):
    ff("-loglevel", "error", *video, "-i", audio, "-i", directory/"english.srt",
       "-f", "ffmetadata", "-i", directory/"chapters.txt",
       "-map", "0:v:0", "-map", "1:a:0", "-map", "2:s:0", "-map_metadata", "3", "-map_chapters", "3",
       "-c:v", "copy", "-c:a", "copy", "-c:s", "mov_text", "-metadata:s:s:0", "language=eng",
       "-metadata:s:a:0", "language=eng", "-disposition:s:0", "0",
       # Bound the QuickTime chapter time base so even long chapter durations fit in 32 bits.
       "-movie_timescale", "24000", "-movflags", "+faststart", file)

def compact(directory, master, audio, timeline):
    # Keep one offline MP4 well under single-file hosting limits, without reducing frame rate.
    duration = timeline["duration"]
    budget = int((LIMIT*.96 - audio.stat().st_size)*8/duration/1000)
    video = directory/"web-video.mp4"
    for pass_number in (1, 2):
        ff("-loglevel", "error", "-i", master, "-map", "0:v:0", "-map_chapters", "-1", "-map_metadata", "-1",
           "-c:v", "libx264", "-threads", "8", "-pix_fmt", "yuv420p", "-preset", "slow",
           "-b:v", f"{budget}k", "-g", str(timeline["fps"]*10), "-pass", str(pass_number),
           "-passlogfile", directory/"distribution", "-f", "mp4", os.devnull if pass_number == 1 else video)
    file = directory/"web.mp4"
    combine(directory, file, ["-i", video], audio)
    return file


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--out", type=Path, default=PROJECT/".build/tour-play/full")
    parser.add_argument("--mix-only", action="store_true")
    parser.add_argument("--keep-mix", action="store_true")
    parser.add_argument("--highlights", action="store_true")
    parser.add_argument("--publish-files", action="store_true", help="Copy verified output into the local docs folder.")
    args = parser.parse_args()
    directory = args.out.resolve()
    timeline = json.loads((directory/"timeline.json").read_text())
    audio = directory/"soundtrack.m4a"
    if not (args.keep_mix and audio.exists()):
        audio = mix(directory, timeline["duration"])
    if args.mix_only:
        return
    master = directory/"master.mp4"
    combine(directory, master, ["-f", "concat", "-safe", "0", "-i", directory/"clips.txt"], audio)
    verify(master, timeline)
    film = master
    if master.stat().st_size > LIMIT:
        film = compact(directory, master, audio, timeline)
        verify(film, timeline)
        assert film.stat().st_size < 99_000_000
    if not args.publish_files:
        return
    stem = "highlights" if args.highlights else "airframe"
    shutil.copyfile(film, WEB/(stem+".mp4"))
    shutil.copyfile(directory/"airframe.vtt", WEB/(stem+".vtt"))
    js = (directory/"film-data.js").read_text()
    if args.highlights:
        js = js.replace("window.AirframeFilm", "window.AirframeHighlights")
    (WEB/("highlights-data.js" if args.highlights else "film-data.js")).write_text(js)
    if not args.highlights:
        shutil.copyfile(directory/"transcript.md", WEB/"transcript.md")
        ff("-loglevel", "error", "-ss", "2.5", "-i", master, "-frames:v", "1", "-q:v", "2", WEB/"assets/poster.jpg")


if __name__ == "__main__":
    main()
