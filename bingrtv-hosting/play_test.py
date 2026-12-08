#!/usr/bin/env python3
"""Test van play.php met de ingebouwde PHP-server (php -S): handtekening, verloop, pad-bewaking, Range, HEAD, CORS.
Maakt een tijdelijke map met testbestanden (willekeurige bytes) en een testsleutel; er komt niets in de repo of op een server.
Gebruik: python3 bingrtv-hosting/play_test.py     (nodig: php 8+ en python3; geen netwerk buiten 127.0.0.1)"""
import hashlib, hmac, http.client, os, shutil, socket, subprocess, sys, tempfile, time, urllib.parse
from pathlib import Path

HERE = Path(__file__).resolve().parent
KEY = "0123456789abcdef" * 4          # alleen een testwaarde, nooit de echte sleutel
fails, steps = [], 0


def check(cond, msg):
    global steps
    steps += 1
    if not cond:
        fails.append(msg)
        print("MISLUKT:", msg)


def link(path, exp=None, key=KEY, raw_path=None):
    exp = int(time.time()) + 3600 if exp is None else exp
    sig = hmac.new(key.encode(), f"{path}|{exp}".encode(), hashlib.sha256).hexdigest()
    return f"/play.php?f={urllib.parse.quote(raw_path or path, safe='')}&e={exp}&s={sig}"


def main():
    tmp = Path(tempfile.mkdtemp(prefix="btvplay_"))
    site, outside = tmp / "site", tmp / "outside"
    (site / "noorse").mkdir(parents=True); (site / "film één").mkdir(); outside.mkdir()
    data = os.urandom(3_500_000)
    (site / "noorse/film.mp4").write_bytes(data)
    (site / "noorse/cover.jpg").write_bytes(b"\xff\xd8" + os.urandom(998))
    (site / "film één/Café 4K.mp4").write_bytes(b"x" * 5000)
    (site / "noorse/leeg.mp4").write_bytes(b"")
    (site / "noorse/x.php").write_text("<?php echo 'uitgevoerd';")
    (site / "noorse/notitie.txt").write_text("geheim")
    (outside / "geheim.mp4").write_bytes(b"buiten de root")
    os.symlink(outside / "geheim.mp4", site / "noorse/link.mp4")
    os.symlink(site / "noorse/x.php", site / "noorse/evil.mp4")
    shutil.copy(HERE / "play.php", site / "play.php")
    (tmp / "bingrtv.key").write_text(KEY + "\n")
    s = socket.socket(); s.bind(("127.0.0.1", 0)); port = s.getsockname()[1]; s.close()
    srv = subprocess.Popen(["php", "-S", f"127.0.0.1:{port}", "-t", str(site)], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
    try:
        for _ in range(50):
            try:
                socket.create_connection(("127.0.0.1", port), timeout=0.2).close(); break
            except OSError:
                time.sleep(0.1)

        def req(method, url, headers=None):
            c = http.client.HTTPConnection("127.0.0.1", port, timeout=15)
            c.request(method, url, headers=headers or {})
            r = c.getresponse(); body = r.read(); c.close()
            return r.status, {k.lower(): v for k, v in r.getheaders()}, body

        L = link("noorse/film.mp4")
        # --- geldig: hele bestand
        st, h, b = req("GET", L)
        check(st == 200 and b == data, f"volledig bestand: {st}, {len(b)} bytes")
        check(h.get("content-type") == "video/mp4" and h.get("accept-ranges") == "bytes" and h.get("content-length") == str(len(data)), f"headers: {h}")
        check(h.get("cache-control") == "private, max-age=3600", f"cache-control: {h.get('cache-control')}")
        check(h.get("x-content-type-options") == "nosniff" and h.get("vary") == "Origin", "nosniff en Vary: Origin")
        # --- Range
        st, h, b = req("GET", L, {"Range": "bytes=0-0"})
        check(st == 206 and b == data[:1] and h.get("content-range") == f"bytes 0-0/{len(data)}", f"bytes=0-0: {st} {h.get('content-range')}")
        st, h, b = req("GET", L, {"Range": "bytes=1000-1999"})
        check(st == 206 and b == data[1000:2000] and h.get("content-range") == f"bytes 1000-1999/{len(data)}" and h.get("content-length") == "1000", "bytes=1000-1999")
        st, h, b = req("GET", L, {"Range": "bytes=3000000-"})
        check(st == 206 and b == data[3000000:] and h.get("content-range") == f"bytes 3000000-{len(data)-1}/{len(data)}", "open einde")
        st, h, b = req("GET", L, {"Range": "bytes=-500"})
        check(st == 206 and b == data[-500:] and h.get("content-range") == f"bytes {len(data)-500}-{len(data)-1}/{len(data)}", "laatste 500 bytes")
        st, h, b = req("GET", L, {"Range": f"bytes=100-{len(data)*10}"})
        check(st == 206 and b == data[100:] and h.get("content-range") == f"bytes 100-{len(data)-1}/{len(data)}", "einde voorbij het bestand wordt afgekapt")
        st, h, b = req("GET", L, {"Range": f"bytes={len(data)}-"})
        check(st == 416 and h.get("content-range") == f"bytes */{len(data)}", f"begin voorbij het einde: {st} {h.get('content-range')}")
        st, h, b = req("GET", L, {"Range": "bytes=-0"})
        check(st == 416, f"bytes=-0: {st}")
        st, h, b = req("GET", L, {"Range": "bytes=500-100"})
        check(st == 200 and b == data, "ongeldig bereik (einde < begin) wordt genegeerd")
        st, h, b = req("GET", L, {"Range": "bytes=0-10,20-30"})
        check(st == 200 and b == data, "meerdere bereiken: hele bestand")
        st, h, b = req("GET", L, {"Range": "items=0-10"})
        check(st == 200 and b == data, "onbekende eenheid wordt genegeerd")
        st, h, b = req("GET", L, {"Range": "bytes=99999999999999999999-"})
        check(st == 416, f"enorm begin: {st}")
        # --- HEAD
        st, h, b = req("HEAD", L)
        check(st == 200 and b == b"" and h.get("content-length") == str(len(data)) and h.get("accept-ranges") == "bytes", f"HEAD: {st}")
        st, h, b = req("HEAD", L, {"Range": "bytes=0-9"})
        check(st == 206 and b == b"" and h.get("content-length") == "10", f"HEAD met Range: {st} {h.get('content-length')}")
        # --- cover en ander pad met spaties/accenten
        st, h, b = req("GET", link("noorse/cover.jpg"))
        check(st == 200 and h.get("content-type") == "image/jpeg" and len(b) == 1000, "cover")
        st, h, b = req("GET", link("film één/Café 4K.mp4"))
        check(st == 200 and b == b"x" * 5000, f"pad met spaties en accenten: {st}")
        st, h, b = req("GET", link("noorse/leeg.mp4"))
        check(st == 200 and b == b"" and h.get("content-length") == "0", f"leeg bestand: {st}")
        # --- 403: handtekening, sleutel, verloop, ontbrekende of rare parameters
        st, h, b = req("GET", link("noorse/film.mp4", exp=int(time.time()) - 5))
        check(st == 403 and b"mp4" not in b, f"verlopen: {st}")
        st, _, _ = req("GET", link("noorse/film.mp4", key="f" * 64))
        check(st == 403, f"andere sleutel: {st}")
        st, _, _ = req("GET", L.replace("noorse%2Ffilm.mp4", "noorse%2Fcover.jpg"))
        check(st == 403, f"handtekening van een ander pad: {st}")
        st, _, _ = req("GET", L.replace("&e=", "&e=9"))
        check(st == 403, f"verloop aangepast: {st}")
        for bad in ["/play.php", "/play.php?f=noorse/film.mp4", "/play.php?f=x&e=1&s=zz", "/play.php?f[]=a&e=1&s=" + "0" * 64,
                    "/play.php?f=noorse%2Ffilm.mp4&e=abc&s=" + "0" * 64, "/play.php?f=noorse%2Ffilm.mp4&e=" + "9" * 12 + "&s=" + "0" * 64]:
            st, _, _ = req("GET", bad)
            check(st == 403, f"ontbrekende of rare parameters {bad[:60]}: {st}")
        st, _, _ = req("GET", L.replace("&s=", "&s=") .replace(L.split("&s=")[1], L.split("&s=")[1].upper()))
        check(st == 200, f"hex in hoofdletters wordt geaccepteerd: {st}")
        # --- padbewaking: ook mét geldige handtekening (de sleutelhouder kan dus nooit buiten de root komen)
        for p in ["../outside/geheim.mp4", "noorse/../../outside/geheim.mp4", "/etc/passwd", "noorse\\film.mp4", "noorse/..%2f..%2foutside/geheim.mp4",
                  "noorse/%2e%2e/film.mp4", ".htaccess", "noorse/.verborgen.mp4", "noorse//film.mp4", "noorse/film.mp4/", "noorse/film.mp4\x00.jpg", "x" * 400 + ".mp4"]:
            st, _, b = req("GET", link(p))
            check(st == 403 and b != data and b"buiten" not in b, f"pad geweigerd {p[:40]!r}: {st}")
        for p, want in [("noorse/x.php", 403), ("noorse/notitie.txt", 403), ("play.php", 403), ("noorse/link.mp4", 404), ("noorse/evil.mp4", 403),
                        ("noorse/bestaat-niet.mp4", 404), ("noorse", 403), ("nieuwe-map/x.mp4", 404)]:
            st, _, b = req("GET", link(p))
            check(st == want and b"uitgevoerd" not in b and b"buiten" not in b, f"{p}: {st} (verwacht {want})")
        # --- methodes en CORS
        st, h, _ = req("POST", L)
        check(st == 405 and h.get("allow", "").startswith("GET"), f"POST: {st}")
        st, h, _ = req("OPTIONS", "/play.php", {"Origin": "https://beheer.bingr.online", "Access-Control-Request-Method": "GET", "Access-Control-Request-Headers": "range"})
        check(st == 204 and h.get("access-control-allow-origin") == "https://beheer.bingr.online" and "range" in h.get("access-control-allow-headers", "").lower(), f"preflight: {st} {h}")
        for origin, want in [("https://bingr.online", "https://bingr.online"), ("https://beheer.bingr.online", "https://beheer.bingr.online"),
                             ("https://evil.example", None), ("https://bingr.online.evil.example", None), ("http://bingr.online", None)]:
            st, h, _ = req("GET", L, {"Origin": origin, "Range": "bytes=0-0"})
            check(h.get("access-control-allow-origin") == want and h.get("vary") == "Origin", f"CORS voor {origin}: {h.get('access-control-allow-origin')}")
            if want:
                check(all(x in h.get("access-control-expose-headers", "") for x in ("Content-Length", "Content-Range", "Accept-Ranges")), "Expose-Headers")
        st, h, _ = req("GET", "/play.php?f=x", {"Origin": "https://bingr.online"})
        check(st == 403 and h.get("access-control-allow-origin") == "https://bingr.online", "ook een fout heeft CORS (status leesbaar)")
        # --- sleutel ontbreekt of is te kort: 500, geen bestand
        (tmp / "bingrtv.key").write_text("kort")
        st, _, b = req("GET", L)
        check(st == 500 and b != data, f"te korte sleutel: {st}")
        (tmp / "bingrtv.key").unlink()
        st, _, b = req("GET", L)
        check(st == 500 and b != data, f"geen sleutel: {st}")
    finally:
        srv.terminate()
        try:
            srv.wait(timeout=5)
        except subprocess.TimeoutExpired:
            srv.kill()
        shutil.rmtree(tmp, ignore_errors=True)
    if fails:
        print(f"{len(fails)} van {steps} controles mislukt"); sys.exit(1)
    print(f"play.php OK: {steps} controles (Range 200/206/416, HEAD, verlopen, handtekening, padbewaking, symlinks, CORS, sleutel)")


if __name__ == "__main__":
    main()
