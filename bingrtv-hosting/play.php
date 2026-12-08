<?php
// BingrTV (build 226): levert een video of cover van bingrtv.bingr.online na controle van een ondertekende link.
//   GET/HEAD /play.php?f=<pad>&e=<unix-verlooptijd>&s=<hex>
//   s = HMAC-SHA256(sleutel, f . "|" . e) in kleine hex, sleutel = de inhoud van ../bingrtv.key (één map boven de webroot;
//   dezelfde waarde als het function-secret BINGRTV_KEY). De links komen uit de Supabase-functie bingrtv en zijn 6 uur geldig.
// Geen geheimen in dit bestand. Alleen mp4, jpg/jpeg, png en webp binnen deze map; nooit een pad buiten de root.
// 200/206/416 (Range), Accept-Ranges, Cache-Control private, CORS voor bingr.online en beheer.bingr.online, streamen in blokken van 1 MB.

declare(strict_types=1);

const BTV_CHUNK = 1048576;                       // 1 MB
const BTV_MAX_PATH = 300;
const BTV_TYPES = [
    'mp4' => 'video/mp4', 'jpg' => 'image/jpeg', 'jpeg' => 'image/jpeg', 'png' => 'image/png', 'webp' => 'image/webp',
];
const BTV_ORIGINS = ['https://bingr.online', 'https://beheer.bingr.online'];

function btv_headers(): void
{
    $origin = $_SERVER['HTTP_ORIGIN'] ?? '';
    header('Vary: Origin');
    if (is_string($origin) && in_array($origin, BTV_ORIGINS, true)) {
        header('Access-Control-Allow-Origin: ' . $origin);
        header('Access-Control-Expose-Headers: Content-Length, Content-Range, Accept-Ranges');
    }
    header('X-Content-Type-Options: nosniff');
    header('X-Robots-Tag: noindex, nofollow');
    header('Referrer-Policy: no-referrer');
}

/** Foutantwoord zonder details (nooit het pad, de sleutel of de reden van afkeuren), met CORS zodat een browser de status kan lezen. */
function btv_fail(int $status, array $extra = []): void
{
    http_response_code($status);
    btv_headers();
    header('Content-Type: text/plain; charset=utf-8');
    header('Cache-Control: no-store');
    foreach ($extra as $h) {
        header($h);
    }
    echo match ($status) { 403 => "Forbidden\n", 404 => "Not found\n", 405 => "Method not allowed\n", 416 => "Range not satisfiable\n", default => "Error\n" };
    exit;
}

/** Pad uit de link: zelfde regels als _shared/bingrtv.ts (cleanPath). Geeft de extensie in kleine letters, of null. */
function btv_path_ext(string $f): ?string
{
    if ($f === '' || strlen($f) > BTV_MAX_PATH || str_starts_with($f, '/') || str_ends_with($f, '/')
        || str_contains($f, '\\') || str_contains($f, '..') || preg_match('/[\x00-\x1f\x7f]/', $f)) {
        return null;
    }
    foreach (explode('/', $f) as $seg) {
        if (preg_match('/^[\p{L}\p{N}][\p{L}\p{N} ._()+,@~-]*$/u', $seg) !== 1 || str_ends_with($seg, '.') || str_ends_with($seg, ' ')) {
            return null;
        }
    }
    $base = basename($f);
    $dot = strrpos($base, '.');
    $ext = $dot === false || $dot === 0 ? '' : strtolower(substr($base, $dot + 1));
    return isset(BTV_TYPES[$ext]) ? $ext : null;
}

/** Eén Range-header -> [begin, end] (inclusief), 'full' (negeren: 200), of 'bad' (416). Alleen één bereik; meerdere = hele bestand. */
function btv_range(?string $header, int $size): array|string
{
    if ($header === null || $header === '') {
        return 'full';
    }
    if (preg_match('/^\s*bytes\s*=\s*(\d*)\s*-\s*(\d*)\s*$/i', $header, $m) !== 1) {
        return 'full';                           // onbekende eenheid, meerdere bereiken of rommel: negeren (RFC 9110)
    }
    [$a, $b] = [$m[1], $m[2]];
    if ($a === '' && $b === '') {
        return 'full';
    }
    if ($a === '') {                             // laatste n bytes
        $n = (int) $b;
        if ($n <= 0 || $size === 0) {
            return 'bad';
        }
        return [max(0, $size - $n), $size - 1];
    }
    if (strlen($a) > 18) {
        return 'bad';
    }
    $start = (int) $a;
    if ($b !== '' && (int) $b < $start) {
        return 'full';                           // ongeldig bereik (einde vóór begin): negeren
    }
    if ($start >= $size) {
        return 'bad';
    }
    $end = $b === '' ? $size - 1 : min((int) $b, $size - 1);
    return [$start, $end];
}

// ---------------------------------------------------------------- aanvraag
$method = $_SERVER['REQUEST_METHOD'] ?? 'GET';
if ($method === 'OPTIONS') {
    http_response_code(204);
    btv_headers();
    header('Access-Control-Allow-Methods: GET, HEAD, OPTIONS');
    header('Access-Control-Allow-Headers: Range, Content-Type');
    header('Access-Control-Max-Age: 86400');
    header('Content-Length: 0');
    exit;
}
if ($method !== 'GET' && $method !== 'HEAD') {
    btv_fail(405, ['Allow: GET, HEAD, OPTIONS']);
}

$f = $_GET['f'] ?? null;
$e = $_GET['e'] ?? null;
$s = $_GET['s'] ?? null;
if (!is_string($f) || !is_string($e) || !is_string($s) || preg_match('/^[0-9]{1,11}$/', $e) !== 1 || preg_match('/^[0-9a-fA-F]{64}$/', $s) !== 1) {
    btv_fail(403);
}
$ext = btv_path_ext($f);
if ($ext === null) {
    btv_fail(403);
}

// sleutel: één map boven de webroot (buiten het bereik van de webserver), minstens 32 tekens
$keyFile = dirname(__DIR__) . DIRECTORY_SEPARATOR . 'bingrtv.key';
$key = is_file($keyFile) && is_readable($keyFile) ? trim((string) file_get_contents($keyFile)) : '';
if (strlen($key) < 32) {
    error_log('bingrtv: bingrtv.key ontbreekt of is korter dan 32 tekens');
    btv_fail(500);
}
$expected = hash_hmac('sha256', $f . '|' . $e, $key);
if (!hash_equals($expected, strtolower($s))) {      // constant-time
    btv_fail(403);
}
if ((int) $e < time()) {
    btv_fail(403);                                  // verlopen (de handtekening klopte al, dus dit lekt niets)
}

// bestand: binnen de root (realpath, ook tegen symlinks naar buiten), een gewoon leesbaar bestand van een toegestaan type
$root = realpath(__DIR__);
$real = $root === false ? false : realpath($root . DIRECTORY_SEPARATOR . $f);
if ($root === false || $real === false || !str_starts_with($real, $root . DIRECTORY_SEPARATOR) || !is_file($real) || !is_readable($real)) {
    btv_fail(404);
}
$realExt = strtolower(pathinfo($real, PATHINFO_EXTENSION));
if (!isset(BTV_TYPES[$realExt])) {
    btv_fail(403);                                  // een symlink naar bv. een .php-bestand
}
clearstatcache(true, $real);
$size = filesize($real);
$mtime = filemtime($real);
if ($size === false) {
    btv_fail(500);
}

$range = btv_range($_SERVER['HTTP_RANGE'] ?? null, $size);
if ($range === 'bad') {
    btv_fail(416, ['Content-Range: bytes */' . $size, 'Accept-Ranges: bytes']);
}
if ($range === 'full') {
    $begin = 0;
    $end = $size - 1;
    http_response_code(200);
} else {
    [$begin, $end] = $range;
    http_response_code(206);
    header("Content-Range: bytes $begin-$end/$size");
}
$length = $size === 0 ? 0 : $end - $begin + 1;

btv_headers();
header('Content-Type: ' . BTV_TYPES[$realExt]);
header('Content-Length: ' . $length);
header('Accept-Ranges: bytes');
header('Cache-Control: private, max-age=3600');
if ($mtime !== false) {
    header('Last-Modified: ' . gmdate('D, d M Y H:i:s', $mtime) . ' GMT');
}
if ($method === 'HEAD' || $length === 0) {
    exit;
}

// streamen in blokken van 1 MB: geen buffering, geen compressie, geen tijdslimiet; stoppen zodra de bezoeker weg is
@set_time_limit(0);
@ini_set('zlib.output_compression', '0');
if (function_exists('apache_setenv')) {
    @apache_setenv('no-gzip', '1');
}
while (ob_get_level() > 0) {
    ob_end_clean();
}
$fh = fopen($real, 'rb');
if ($fh === false) {
    exit;
}
if ($begin > 0 && fseek($fh, $begin) !== 0) {
    fclose($fh);
    exit;
}
$left = $length;
while ($left > 0 && !feof($fh) && connection_status() === CONNECTION_NORMAL) {
    $chunk = fread($fh, (int) min(BTV_CHUNK, $left));
    if ($chunk === false || $chunk === '') {
        break;
    }
    echo $chunk;
    $left -= strlen($chunk);
    flush();
}
fclose($fh);
