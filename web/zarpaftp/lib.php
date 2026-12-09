<?php
// ZarpaFTP — web única. La versión visible, los precios y los idiomas se controlan desde /admin/.
declare(strict_types=1);

const DATA = __DIR__ . '/data';

function read_json(string $file, $default = []) {
    $raw = @file_get_contents($file);
    $j = $raw === false ? null : json_decode($raw, true);
    return $j ?? $default;
}

function cfg(): array {
    static $c = null;
    if ($c === null) {
        $c = read_json(DATA . (is_file(DATA . '/config.json') ? '/config.json' : '/config.example.json'), []);
        $c += ['version' => '1.0.0', 'versions' => ['1.0.0'], 'launch_date' => '',
               'appstore' => '', 'orbita' => '', 'site_url' => 'https://zarpaftp.davidvazguijarro.es', 'admin_hash' => ''];
    }
    return $c;
}

function save_cfg(array $c): bool {
    $tmp = DATA . '/config.json.tmp';
    if (file_put_contents($tmp, json_encode($c, JSON_PRETTY_PRINT | JSON_UNESCAPED_UNICODE | JSON_UNESCAPED_SLASHES), LOCK_EX) === false) return false;
    return rename($tmp, DATA . '/config.json');
}

function h(string $s): string { return htmlspecialchars($s, ENT_QUOTES | ENT_SUBSTITUTE, 'UTF-8'); }
function ver_ok(string $v): bool { return (bool)preg_match('/^\d+\.\d+\.\d+$/', $v); }
function ver_ge(string $a, string $b): bool { return version_compare($a, $b, '>='); }

function all_versions(): array {
    $c = cfg();
    $vs = $c['versions'];
    foreach (read_json(DATA . '/features.json')['features'] ?? [] as $f) $vs[] = $f['since'];
    foreach (read_json(DATA . '/languages.json') as $l) $vs[] = $l['since'];
    $vs = array_values(array_unique(array_filter($vs, 'ver_ok')));
    usort($vs, 'version_compare');
    return $vs;
}

const LAUNCH_PRICES = [1 => 4.99, 8 => 7.99, 15 => 10.99, 31 => 14.99];

function launch_date(string $value): ?DateTimeImmutable {
    $day = DateTimeImmutable::createFromFormat('!Y-m-d', $value, new DateTimeZone('Europe/Madrid'));
    return $day && $day->format('Y-m-d') === $value ? $day : null;
}

// A null stage means the launch has not started. Count calendar days in Spain.
function price_stage(string $launch, ?DateTimeImmutable $now = null): ?int {
    $start = launch_date($launch);
    if (!$start) return null;
    $today = ($now ?? new DateTimeImmutable())->setTimezone($start->getTimezone())->setTime(0, 0);
    if ($today < $start) return null;
    $day = 1 + (int)$start->diff($today)->format('%a');
    foreach (array_reverse(array_keys(LAUNCH_PRICES)) as $first) {
        if ($day >= $first) return $first;
    }
    return null;
}

function languages_for(string $v): array {
    $out = [];
    foreach (read_json(DATA . '/languages.json') as $l) if (ver_ge($v, $l['since']) && is_file(__DIR__ . "/lang/{$l['code']}.json")) $out[] = $l['code'];
    return $out;
}

function load_lang(string $code): ?array {
    if (!preg_match('/^[a-z]{2}(-[A-Za-z]+)?$/', $code)) return null;
    $f = __DIR__ . "/lang/$code.json";
    return is_file($f) ? read_json($f) : null;
}

function fmt_price(float $p, array $L): string {
    return str_replace('{n}', number_format($p, 2, $L['dec'], ''), $L['cur']);
}

function icon_svg(string $name): string {
    static $icons = null; $icons ??= read_json(DATA . '/icons.json');
    return '<svg class="ic" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.8" stroke-linecap="round" stroke-linejoin="round" aria-hidden="true">' . ($icons[$name] ?? '') . '</svg>';
}

function flag_svg(string $code): string {
    static $flags = null; $flags ??= read_json(DATA . '/flags.json');
    return '<svg class="flag" viewBox="0 0 30 20" width="22" height="15" aria-hidden="true"><g>' . ($flags[$code] ?? '') . '</g><rect width="30" height="20" fill="none" stroke="rgba(0,0,0,.28)"/></svg>';
}

/** Rellena {price}, {n} y {langlist} */
function fill(string $s, array $ctx): string { return strtr($s, $ctx); }
