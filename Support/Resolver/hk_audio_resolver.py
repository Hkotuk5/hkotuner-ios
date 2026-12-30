import json
import math
import os
import re
import tempfile
from pathlib import Path
from urllib.parse import urlsplit

import certifi
from yt_dlp import YoutubeDL
from yt_dlp.utils import DownloadError


os.environ["SSL_CERT_FILE"] = certifi.where()


class ResolverError(Exception):
    def __init__(self, code, reason=None):
        super().__init__(code)
        self.reason = reason


class ResolverLog:
    def __init__(self):
        self.messages = []

    def debug(self, _message):
        pass

    def warning(self, message):
        self.messages.append(message)

    error = warning


def https_url(address):
    if not isinstance(address, str):
        return None
    try:
        parts = urlsplit(address)
        if parts.scheme == "https" and parts.hostname and parts.username is None and parts.password is None:
            return parts
    except ValueError:
        pass
    return None


def extract(address, *, flat=False, skip=()):
    logger = ResolverLog()
    with tempfile.TemporaryDirectory(prefix="hkotuner-audio-") as scratch:
        settings = {
            "quiet": True,
            "logger": logger,
            "cachedir": False,
            "noplaylist": True,
            "extract_flat": "in_playlist" if flat else False,
            "skip_download": True,
            "socket_timeout": 12,
            "retries": 0,
            "extractor_retries": 0,
            "js_runtimes": {},
            "remote_components": set(),
            "extractor_args": {"youtube": {"skip": list(skip)}},
            # Metadata extraction must not try to launch FFmpeg.
            "ffmpeg_location": str(Path(scratch) / "missing-ffmpeg"),
        }
        try:
            with YoutubeDL(settings) as resolver:
                return resolver.extract_info(address, download=False)
        except DownloadError as failure:
            detail = " ".join([str(failure), *logger.messages]).lower()
            if "not a bot" in detail:
                raise ResolverError("bot_check") from None
            if "429" in detail:
                raise ResolverError("rate_limited") from None
            if "confirm your age" in detail:
                raise ResolverError("age_check") from None
            raise ResolverError("unavailable", reason(str(failure))) from None


def reason(text):
    """What the site said, without yt-dlp's own prefix and advice."""
    text = re.sub(r"^(ERROR: )?(\[[^\]]+\] )?([\w-]+: )?", "", text.strip())
    return re.split(r"\n|https?://|Use --|See  ", text)[0].strip()[:140]


def resolve(address, *, download=False, quality=0):
    parts = https_url(address)
    if not parts or parts.hostname not in {
        "youtube.com", "www.youtube.com", "music.youtube.com", "youtu.be", "soundcloud.com",
    }:
        raise ResolverError("unsupported_link")
    # YouTube cuts some plain files off after the first megabyte: the playlist must come along.
    return pick(extract(address, skip=("dash",)), download=download, quality=quality)


def pick(info, *, download, quality):
    formats = list(reversed(info.get("formats", [])))
    if download:
        # Prefer an AVFoundation-compatible file, then a downloadable HLS asset.
        formats.sort(key=lambda audio: (audio.get("protocol") or "").startswith("m3u8"))
    def preference(audio):
        rate = audio.get("abr") or audio.get("tbr")
        if not isinstance(rate, (int, float)) or not math.isfinite(rate) or rate <= 0:
            return (0, 0)
        if not quality or rate <= quality * 1.05:
            return (2, rate)
        return (1, -rate)

    result = None
    for audio in sorted(formats, key=preference, reverse=True):
        protocol = audio.get("protocol") or ""
        if (audio.get("vcodec") == "none"
                # YouTube's playlists do not name their codec at all
                and audio.get("acodec") != "none"
                and not audio.get("has_drm")
                and "preview" not in (audio.get("format_id") or "").lower()
                and https_url(audio.get("url"))
                and (protocol.startswith("m3u8") or audio.get("ext") in {"m4a", "mp3", "aac"})):
            if result is None:
                result = {"url": audio["url"], "format": audio.get("ext"), "protocol": protocol}
            if protocol.startswith("m3u8"):
                result.setdefault("stream", audio["url"])
    if result is None:
        raise ResolverError("no_audio_format")
    duration = info.get("duration")
    if isinstance(duration, (int, float)) and math.isfinite(duration) and duration > 0:
        result["duration"] = duration
    return result


def search_soundcloud(query):
    phrase = query.strip()[:200]
    if not phrase:
        return []
    info = extract(f"scsearch20:{phrase}", flat=True)
    tracks = []
    for item in info.get("entries", []):
        if not item:
            continue
        address = item.get("webpage_url")
        parts = https_url(address)
        if not parts or parts.hostname != "soundcloud.com" or not item.get("title"):
            continue
        tracks.append({
            "id": f"sc:{address}",
            "source": "soundcloud",
            "title": item["title"],
            "artist": item.get("uploader") or "SoundCloud",
            "url": address,
            "duration": item.get("duration"),
            "thumbnail": item.get("thumbnail"),
        })
    return tracks


def search_youtube(query):
    phrase = query.strip()[:200]
    if not phrase:
        return []
    return [{
        "id": f"yt:{item['id']}",
        "source": "youtube",
        "title": item["title"],
        "artist": (item.get("channel") or "YouTube").removesuffix(" - Topic"),
        "url": f"https://www.youtube.com/watch?v={item['id']}",
        "duration": item["duration"],
    } for item in extract(f"ytsearch12:{phrase}", flat=True).get("entries", [])
        if item and item.get("id") and item.get("title") and item.get("duration")]


def request(raw):
    try:
        payload = json.loads(raw)
        if payload["operation"] in {"resolve", "download"}:
            response = resolve(payload["value"], download=payload["operation"] == "download",
                               quality=int(payload.get("quality", 0)))
        elif payload["operation"] == "search":
            response = {"tracks": search_soundcloud(payload["value"])}
        elif payload["operation"] == "search_youtube":
            response = {"tracks": search_youtube(payload["value"])}
        elif payload["operation"] == "warm":
            # The first song must not wait for the modules to load.
            with YoutubeDL({"quiet": True, "logger": ResolverLog(), "cachedir": False}) as resolver:
                resolver.get_info_extractor("Youtube")
            response = {}
        else:
            response = {"error": "unsupported_operation"}
    except ResolverError as failure:
        response = {"error": str(failure), "reason": failure.reason}
    except Exception:
        response = {"error": "runtime_error"}
    return json.dumps(response, ensure_ascii=False)
