"""Run with Python 3.13: PYTHONPATH=Support/PythonRuntime/app_packages:Support/Resolver python tools/test_resolver.py"""
import hk_audio_resolver as resolver


def audio(name, protocol, ext, **more):
    return {"format_id": name, "protocol": protocol, "ext": ext, "url": f"https://x.y/{name}", "vcodec": "none", **more}


playlists = [audio("233", "m3u8_native", "mp4"), audio("234", "m3u8_native", "mp4")]  # YouTube names no codec here
file = audio("140", "https", "m4a", abr=129, acodec="mp4a.40.2")
silent = audio("sb0", "mhtml", "mhtml", acodec="none")

both = resolver.pick({"formats": [silent, *playlists, file], "duration": 5}, download=False, quality=0)
assert both == {"url": "https://x.y/140", "format": "m4a", "protocol": "https", "stream": "https://x.y/234", "duration": 5}
assert resolver.pick({"formats": playlists}, download=True, quality=0)["url"] == "https://x.y/234"
assert "stream" not in resolver.pick({"formats": [file]}, download=False, quality=0)
assert resolver.reason("ERROR: [youtube] GywV7rF7fzs: Video unavailable. This video is private") == "Video unavailable. This video is private"
assert resolver.reason("ERROR: [soundcloud] 236: This video is DRM protected") == "This video is DRM protected"
try:
    resolver.pick({"formats": [silent]}, download=False, quality=0)
    raise SystemExit("a silent format was picked")
except resolver.ResolverError:
    print("ok")
