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
$price = fmt_price(price_for($version), $L);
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
<meta name="color-scheme" content="light dark"><meta property="og:title" content="<?= h($title) ?>"><meta property="og:description" content="<?= h($desc) ?>"><meta property="og:type" content="website">
<?php if ($vq !== ''): ?><meta name="robots" content="noindex"><?php endif; ?>
<link rel="canonical" href="<?= h($site . '/' . ($code === 'es' ? '' : $code . '/') . $pageName) ?>">
<?php foreach ($langs as $lc): ?><link rel="alternate" hreflang="<?= h($lc) ?>" href="<?= h($site . '/' . ($lc === 'es' ? '' : $lc . '/') . $pageName) ?>">
<?php endforeach; ?><link rel="alternate" hreflang="x-default" href="<?= h($site . '/' . $pageName) ?>">
<link rel="icon" href="<?= h($base) ?>/favicon.svg" type="image/svg+xml"><link rel="stylesheet" href="<?= h($base) ?>/style.css"></head><body>
<header class="top"><div class="wrap bar"><a class="brand" href="<?= h(url_for($base, $code, '', $vq)) ?>"><img src="<?= h($base) ?>/favicon.svg" alt="" width="28" height="28"><span>ZarpaFTP</span></a><nav>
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
<section class="hero"><div class="wrap"><img class="appicon" src="<?= h($base) ?>/favicon.svg" alt="ZarpaFTP" width="112" height="112"><h1><?= h($L['h1']) ?></h1><p class="sub"><?= h($L['sub']) ?></p>
<p><a class="btn" href="<?= h($c['appstore']) ?>"><?= h($L['cta']) ?></a></p><p class="price"><?= h(fill($L['price'], $ctx)) ?></p></div></section>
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
<section id="proyectos"><div class="wrap narrow"><h2><?= h($L['proj_h']) ?></h2><article class="card"><h3>Órbita</h3><p><?= h($L['proj_p']) ?></p><p><a class="btn" href="<?= h($c['orbita']) ?>" rel="noopener"><?= h($L['proj_cta']) ?></a></p></article></div></section>
<?php endif; ?>
<?php endif; ?>
</main>
<footer><div class="wrap foot"><span><?= h($L['foot']) ?> · <a href="https://x.com/davidvaz1999" rel="noopener">@davidvaz1999</a></span><span><a href="<?= h(url_for($base, $code, 'privacidad', $vq)) ?>"><?= h($L['pr']) ?></a> · <a href="<?= h(url_for($base, $code, 'soporte', $vq)) ?>"><?= h($L['su']) ?></a></span></div></footer>
<script>document.addEventListener("click",function(e){document.querySelectorAll(".langsel[open]").forEach(function(d){if(!d.contains(e.target))d.removeAttribute("open")})})</script>
</body></html>
