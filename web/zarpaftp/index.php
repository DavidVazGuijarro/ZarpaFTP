<?php
declare(strict_types=1);
require __DIR__ . '/lib.php';
session_name('zarpaftp_admin');
if (isset($_COOKIE['zarpaftp_admin'])) session_start(['cookie_httponly' => true, 'cookie_samesite' => 'Strict', 'read_and_close' => true]);

$c = cfg();
$version = $c['version'];
// Vista previa de otra versión: solo para el administrador con sesión iniciada.
if (isset($_GET['v']) && ver_ok((string)$_GET['v']) && !empty($_SESSION['admin'] ?? null)) $version = (string)$_GET['v'];

$code = (string)($_GET['lang'] ?? 'es');
$page = (string)($_GET['page'] ?? '');
$langs = languages_for($version);
if (!in_array($code, $langs, true)) { http_response_code(404); $code = 'es'; $page = '404'; }
$L = load_lang($code);
if (!$L) { http_response_code(500); exit('Idioma no disponible'); }

$base = rtrim(str_replace('\\', '/', dirname($_SERVER['SCRIPT_NAME'])), '/');
$site = rtrim($c['site_url'], '/');
$vq = isset($_GET['v']) && !empty($_SESSION['admin'] ?? null) ? '?v=' . urlencode($version) : '';
$stage = price_stage($c['launch_date']);
$price = fmt_price(LAUNCH_PRICES[$stage ?? 1], $L);
$storeReady = preg_match('~^https://apps[.]apple[.]com/[^?#]*id[0-9]+(?:[/?#]|$)~D', (string)$c['appstore']) && $stage !== null;
$meta = read_json(DATA . '/features.json');
$ctx = ['{price}' => $price, '{n}' => (string)count($langs)];
$names = [];
foreach ($langs as $lc) { $x = load_lang($lc); if ($x) $names[$lc] = $x['name']; }
$ctx['{langlist}'] = implode(' · ', $names);

function url_for(string $base, string $lc, string $page, string $vq): string {
    $path = $base . '/' . ($lc === 'es' ? '' : $lc . '/') . $page;
    return rtrim($path, '/') === $base ? $base . '/' . $vq : $path . $vq;
}

$pageName = $page === 'soporte' ? 'soporte' : ($page === 'privacidad' ? 'privacidad' : '');
$title = $L['t']; $desc = fill(ver_ge($version, '1.2.0') ? $L['d_pro'] : $L['d_free'], $ctx);
if ($pageName === 'soporte') { $title = $L['sup_t'] . ' — ZarpaFTP'; $desc = $L['sup_p']; }
if ($pageName === 'privacidad') { $title = $L['pv_t'] . ' — ZarpaFTP'; $desc = $L['pv'][0][1]; }
if ($page === '404') { $title = 'ZarpaFTP'; }
$self = $pageName;
?>
<!DOCTYPE html>
<html lang="<?= h($code === 'zh' ? 'zh-Hans' : $code) ?>"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1">
<title><?= h($title) ?></title><meta name="description" content="<?= h($desc) ?>">
<meta name="color-scheme" content="light"><meta property="og:title" content="<?= h($title) ?>"><meta property="og:description" content="<?= h($desc) ?>"><meta property="og:type" content="website">
<?php if ($vq !== ''): ?><meta name="robots" content="noindex"><?php endif; ?>
<link rel="canonical" href="<?= h($site . '/' . ($code === 'es' ? '' : $code . '/') . $pageName) ?>">
<?php foreach ($langs as $lc): ?><link rel="alternate" hreflang="<?= h($lc) ?>" href="<?= h($site . '/' . ($lc === 'es' ? '' : $lc . '/') . $pageName) ?>">
<?php endforeach; ?><link rel="alternate" hreflang="x-default" href="<?= h($site . '/' . $pageName) ?>">
<link rel="icon" href="<?= h($base) ?>/assets/zarpaftp.webp" type="image/webp"><link rel="stylesheet" href="<?= h($base) ?>/style.css"><link rel="stylesheet" href="<?= h($base) ?>/assets/projects.css"></head><body>
<header class="top"><div class="wrap bar"><a class="brand" href="<?= h(url_for($base, $code, '', $vq)) ?>"><img src="<?= h($base) ?>/assets/zarpaftp.webp" alt="" width="28" height="28"><span>ZarpaFTP</span></a><nav>
<?php foreach (array_combine(['funciones', 'protocolos', 'idiomas', 'faq'], $L['nav']) as $id => $n): ?><a href="<?= h(url_for($base, $code, '', $vq)) ?>#<?= $id ?>"><?= h($n) ?></a><?php endforeach; ?>
<details class="langsel"><summary aria-label="Idioma / Language"><?= flag_svg($code) ?><span><?= h($L['name']) ?></span></summary><ul>
<?php foreach ($names as $lc => $nm): ?><li><a href="<?= h(url_for($base, $lc, $self, $vq)) ?>" hreflang="<?= h($lc) ?>"<?= $lc === $code ? ' aria-current="true"' : '' ?>><?= flag_svg($lc) ?><span><?= h($nm) ?></span></a></li>
<?php endforeach; ?></ul></details></nav></div></header>
<main>
<?php if ($pageName === 'soporte'): ?>
<section><div class="wrap narrow prose"><h1><?= h($L['sup_t']) ?></h1><p class="lead"><?= h($L['sup_p']) ?></p><ul class="contact">
<?php foreach ($L['sup_items'] as $i => [$a, $b]): ?><li><strong><?= h($a) ?></strong><?php if ($i === 0): ?> <a href="https://x.com/davidvaz1999" rel="noopener"><?= h($b) ?></a><?php else: ?><span><?= h($b) ?></span><?php endif; ?></li>
<?php endforeach; ?></ul>
<?php foreach ($L['sup_tips'] as [$a, $b]): ?><details><summary><?= h($a) ?></summary><p><?= h($b) ?></p></details><?php endforeach; ?></div></section>
<?php elseif ($pageName === 'privacidad'): ?>
<section><div class="wrap narrow prose"><h1><?= h($L['pv_t']) ?></h1><p class="muted"><?= h($L['pv_upd']) ?></p>
<?php foreach ($L['pv'] as [$a, $b]): ?><h2><?= h($a) ?></h2><p><?= h($b) ?></p><?php endforeach; ?></div></section>
<?php else: ?>
<section class="hero"><svg class="orbit" aria-hidden="true" viewBox="0 0 1350 680" fill="none"><g transform="rotate(-16 675 340)" stroke="#8974e8" stroke-opacity=".29"><ellipse cx="675" cy="340" rx="705" ry="206"/><ellipse cx="675" cy="340" rx="756" ry="242" stroke-dasharray="3 8"/></g><defs><radialGradient id="ball" cx=".28" cy=".2" r=".82"><stop stop-color="#f8eeff"/><stop offset=".48" stop-color="#9976ff"/><stop offset="1" stop-color="#4330bb"/></radialGradient></defs><circle cx="1150" cy="61" r="17" fill="url(#ball)"/><circle cx="165" cy="352" r="10" fill="url(#ball)"/><path fill="#9277ef" d="M225 95q0 15 15 15-15 0-15 15 0-15-15-15 15 0 15-15M1090 292q0 12 12 12-12 0-12 12 0-12-12-12 12 0 12-12"/></svg><div class="wrap"><img class="appicon" src="<?= h($base) ?>/assets/zarpaftp.webp" alt="ZarpaFTP" width="90" height="90"><h1><?= h($L['h1']) ?></h1><p class="sub"><?= h($L['sub']) ?></p>
<p><?php if ($storeReady): ?><a class="btn" href="<?= h($c['appstore']) ?>"><?= h($L['cta']) ?></a><?php else: ?><a class="btn" href="#precios"><?= h($L['campaign']) ?></a><?php endif; ?></p><p class="price"><?= h(fill($L['price'], $ctx)) ?></p></div></section>
<section id="precios"><div class="wrap"><h2><?= h($L['campaign']) ?></h2>
<ol class="price-grid"><?php foreach (LAUNCH_PRICES as $day => $value): ?><li<?= $stage === $day ? ' aria-current="true"' : '' ?>><span><?= h($L['days']) ?> <?= [1=>'1–7',8=>'8–14',15=>'15–30',31=>'31+'][$day] ?></span><strong><?= h(fmt_price($value, $L)) ?></strong></li><?php endforeach; ?></ol></div></section>
<section id="funciones"><div class="wrap"><h2><?= h($L['fh']) ?></h2><div class="grid">
<?php foreach ($meta['features'] as $f): if (!ver_ge($version, $f['since']) || empty($L['features'][$f['id']])) continue; [$t, $d] = $L['features'][$f['id']]; ?>
<article class="card"><?= icon_svg($f['icon']) ?><h3><?= h(fill($t, $ctx)) ?></h3><p><?= h(fill($d, $ctx)) ?></p></article>
<?php endforeach; ?></div></div></section>
<section id="protocolos" class="alt"><div class="wrap narrow"><h2><?= h($L['ph']) ?></h2><p class="lead"><?= h($L['pp']) ?></p><ol class="protos">
<?php foreach ($L['protos'] as [$a, $b]): ?><li><strong><?= h($a) ?></strong><span><?= h($b) ?></span></li><?php endforeach; ?></ol></div></section>
<section id="idiomas"><div class="wrap narrow"><h2><?= h($L['lh']) ?></h2><p class="lead"><?= h($L['lp']) ?></p><ul class="chips">
<?php foreach ($names as $nm): ?><li><?= h($nm) ?></li><?php endforeach; ?></ul></div></section>
<section id="faq" class="alt"><div class="wrap narrow"><h2><?= h($L['qh']) ?></h2>
<?php foreach ($meta['faq'] as $q): if (!ver_ge($version, $q['since']) || empty($L['faq'][$q['id']])) continue; [$a, $b] = $L['faq'][$q['id']]; ?>
<details><summary><?= h($a) ?></summary><p><?= h(fill($b, $ctx)) ?></p></details><?php endforeach; ?></div></section>
<?php if (!empty($c['orbita'])): ?>
<section id="proyectos" class="project-pair"><div><h2><?= h($L['proj_h']) ?></h2><article class="project-tile"><img src="<?= h($base) ?>/assets/orbita.webp" alt="" width="72" height="72"><div><h3>Órbita</h3><p><?= h($L['proj_p']) ?></p></div><a class="btn" href="<?= h(rtrim($c['orbita'], '/') . ($code === 'en' ? '/en/' : '/')) ?>" rel="noopener"><?= h($L['proj_cta']) ?> →</a></article></div></section>
<?php endif; ?>
<?php endif; ?>
</main>
<footer><div class="wrap foot"><span><?= h($L['foot']) ?> · <a href="https://x.com/davidvaz1999" rel="noopener">@davidvaz1999</a></span><span><a href="<?= h(url_for($base, $code, 'privacidad', $vq)) ?>"><?= h($L['pr']) ?></a> · <a href="<?= h(url_for($base, $code, 'soporte', $vq)) ?>"><?= h($L['su']) ?></a></span></div></footer>
<script>document.addEventListener("click",function(e){document.querySelectorAll(".langsel[open]").forEach(function(d){if(!d.contains(e.target))d.removeAttribute("open")})})</script>
</body></html>
