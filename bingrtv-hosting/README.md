# BingrTV: hosting (bingrtv.bingr.online)

Dit zijn de bestanden die **Léon zelf** op de hosting van https://bingrtv.bingr.online zet. Er staat niets geheims in (de repo is openbaar); de sleutel staat alleen op de hosting en als GitHub-secret.

## Hoe het werkt

- De video's (mp4) en covers staan als gewone bestanden in de webroot van bingrtv.bingr.online, bijvoorbeeld `noorse-kerst-lodge-4k/Cozy_Christmas_Cabin_3u_4K.mp4`.
- `.htaccess` weigert **alles** behalve `play.php`: de bestanden zijn nooit rechtstreeks op te halen.
- De Supabase-functie `bingrtv` geeft de apps ondertekende links, 6 uur geldig:
  `https://bingrtv.bingr.online/play.php?f=<pad>&e=<verlooptijd>&s=<handtekening>`
  met `s = HMAC-SHA256(sleutel, pad + "|" + verlooptijd)` in kleine hex.
- `play.php` controleert de handtekening (constant-time) en de verlooptijd, houdt het pad binnen de map (`realpath`, ook tegen symlinks naar buiten) en levert alleen `.mp4`, `.jpg`, `.jpeg`, `.png` en `.webp`. Het ondersteunt Range-verzoeken (200, 206, 416), HEAD, `Accept-Ranges`, `Cache-Control: private, max-age=3600` en CORS voor https://bingr.online en https://beheer.bingr.online. Het streamt in blokken van 1 MB, dus ook een 4K-film van enkele GB kost weinig geheugen.
- Een fout geeft alleen een korte tekst (403 bij een slechte of verlopen link, 404 als het bestand ontbreekt); nooit het pad of de sleutel.

## Eenmalig instellen

1. **Sleutel maken** (op je eigen computer of op de hosting):
   ```
   openssl rand -hex 32
   ```
   Dat geeft 64 tekens. Bewaar ze in een wachtwoordbeheerder; zet ze **nergens** in de repo, een chat of een log.
2. **Op de hosting**: maak het bestand `bingrtv.key` met alleen die 64 tekens, **één map boven de webroot** van bingrtv.bingr.online (dus naast de map van het subdomein, niet erin). Voorbeeld: staat de webroot op `/home/jij/domains/bingrtv.bingr.online/public_html/`, dan komt de sleutel in `/home/jij/domains/bingrtv.bingr.online/bingrtv.key`. Zet de rechten zo streng als de hosting toelaat (`chmod 600`). `play.php` zoekt het bestand op `dirname(__DIR__)/bingrtv.key`.
3. **Op GitHub**: zet dezelfde waarde als repository-secret `BINGRTV_KEY` in **LRvdLinden/iptv-ios-appletv** (Settings, Secrets and variables, Actions). Start daarna de workflow *Backend* opnieuw: die zet het als function-secret `BINGRTV_KEY` op Supabase (de functies `bingrtv` en `admin` gebruiken het). Zolang het secret ontbreekt geeft `bingrtv` (actie `list`) een 503 `not_configured` en toont de workflow een melding, geen fout.
4. **Bestanden uploaden** naar de webroot van bingrtv.bingr.online: `play.php` en `.htaccess` uit deze map. (`play_test.py` en deze README hoeven niet.) Staat er al een `.htaccess`, neem dan alleen de regels hierboven over of vervang hem, zodat alles behalve `play.php` geweigerd wordt.
5. **Video's, covers en posters** (de optionele 2:3-poster voor Series is een jpg, png of webp zoals de cover) zet je in submappen van de webroot. Gebruik in namen letters, cijfers, spaties en `. _ - ( ) + , @ ~` (geen `..`, geen verborgen bestanden die met een punt beginnen). In het beheer (tab BingrTV) plak je de volledige adressen, bijvoorbeeld `https://bingrtv.bingr.online/noorse-kerst-lodge-4k/Cozy_Christmas_Cabin_3u_4K.mp4`; de knop *Controleer links* test of ze bereikbaar zijn.

## Vereisten

- PHP 8.0 of nieuwer, Apache met `mod_rewrite` en (aanbevolen) `mod_headers`. Op nginx werkt `.htaccess` niet: zet daar `location = /play.php` naar PHP en weiger de rest (`location / { return 403; }`).
- Geen PHP-uitvoerbuffering of compressie voor `play.php` (het script zet ze zelf uit waar de hosting dat toestaat). Zit er een reverse proxy of CDN voor die responses bufferen of begrenst (bijvoorbeeld Cloudflare op grote bestanden), zet dan voor `play.php` de cache/buffering uit of laat bingrtv.bingr.online rechtstreeks naar de server wijzen.
- `max_execution_time` mag niet kort zijn voor `play.php`; het script probeert `set_time_limit(0)` en stopt zodra de kijker wegvalt.

## Testen

Lokaal (zonder Apache, met de ingebouwde PHP-server): `python3 bingrtv-hosting/play_test.py`. Dat test handtekening, verlopen links, Range, HEAD, padbewaking, symlinks, CORS en een ontbrekende sleutel met een testsleutel en tijdelijke bestanden.

Op de hosting, met een echte link uit het beheer of de app:

```
curl -s -D - -o /dev/null -H "Range: bytes=0-0" "<link uit de app>"      # verwacht 206 en Content-Range
curl -s -o /dev/null -w '%{http_code}\n' https://bingrtv.bingr.online/noorse-kerst-lodge-4k/Cozy_Christmas_Cabin_3u_4K.mp4   # verwacht 403
curl -s -o /dev/null -w '%{http_code}\n' https://bingrtv.bingr.online/.htaccess                                                # verwacht 403
```

## Problemen

- **403 bij een geldige link**: de sleutel in `bingrtv.key` is niet dezelfde als het function-secret `BINGRTV_KEY` (let op spaties en regeleinden; het script knipt witruimte weg), of de klok van de hosting loopt erg voor of achter. Het beheer meldt dit bij *Controleer links* als "geweigerd (403)".
- **500**: `bingrtv.key` ontbreekt, staat op de verkeerde plek of is korter dan 32 tekens (de reden staat alleen in het foutlog van de hosting, zonder de sleutel).
- **404**: de handtekening klopte, maar het bestand staat niet (op dat pad) in de webroot.
- **De sleutel vervangen**: zet de nieuwe waarde op beide plaatsen (hosting en GitHub-secret, daarna *Backend* draaien). Tussen die twee stappen geven bestaande links 403; apps vernieuwen hun lijst dan vanzelf.
