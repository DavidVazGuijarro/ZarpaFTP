<?php
declare(strict_types=1);
require dirname(__DIR__) . '/lib.php';

session_name('zarpaftp_admin');
$secure = !empty($_SERVER['HTTPS']) && $_SERVER['HTTPS'] !== 'off';
session_set_cookie_params(['lifetime' => 0, 'path' => '/', 'httponly' => true, 'samesite' => 'Strict', 'secure' => $secure]);
session_start();
header('X-Frame-Options: DENY'); header('Referrer-Policy: same-origin'); header('X-Robots-Tag: noindex');

$c = cfg();
$msg = ''; $err = '';
$self = strtok($_SERVER['REQUEST_URI'], '?');
$siteBase = rtrim(dirname(dirname($self)), '/') . '/';

if (empty($_SESSION['csrf'])) $_SESSION['csrf'] = bin2hex(random_bytes(16));
function csrf_ok(): bool { return hash_equals($_SESSION['csrf'] ?? '', (string)($_POST['csrf'] ?? '')); }

// ---- Límite de intentos de acceso (por IP, 8 en 15 minutos)
function attempts_file(): string { return DATA . '/attempts.json'; }
function too_many(): bool {
    $a = read_json(attempts_file()); $ip = $_SERVER['REMOTE_ADDR'] ?? '?'; $now = time();
    $list = array_values(array_filter($a[$ip] ?? [], fn($t) => $t > $now - 900));
    return count($list) >= 8;
}
function note_attempt(): void {
    $a = read_json(attempts_file()); $ip = $_SERVER['REMOTE_ADDR'] ?? '?'; $now = time();
    foreach ($a as $k => $v) { $a[$k] = array_values(array_filter($v, fn($t) => $t > $now - 900)); if (!$a[$k]) unset($a[$k]); }
    $a[$ip][] = $now;
    @file_put_contents(attempts_file(), json_encode($a), LOCK_EX);
}

if (isset($_GET['salir'])) { $_SESSION = []; session_destroy(); header('Location: ' . $self); exit; }

// ---- Acceso
if (empty($_SESSION['admin'])) {
    if ($_SERVER['REQUEST_METHOD'] === 'POST' && csrf_ok()) {
        if (too_many()) { $err = 'Demasiados intentos. Espera unos minutos.'; }
        elseif ($c['admin_hash'] !== '' && password_verify((string)($_POST['password'] ?? ''), $c['admin_hash'])) {
            session_regenerate_id(true); $_SESSION['admin'] = true; $_SESSION['csrf'] = bin2hex(random_bytes(16));
            header('Location: ' . $self); exit;
        } else { note_attempt(); usleep(400000); $err = 'Contraseña incorrecta.'; }
    }
    page_head('Acceso');
    ?>
<main class="box"><h1>Administración de ZarpaFTP</h1>
<?php if ($err): ?><p class="err"><?= h($err) ?></p><?php endif; ?>
<form method="post"><input type="hidden" name="csrf" value="<?= h($_SESSION['csrf']) ?>">
<label>Contraseña<input type="password" name="password" autofocus autocomplete="current-password" required></label>
<button>Entrar</button></form></main></body></html>
<?php exit; }

// ---- Acciones
if ($_SERVER['REQUEST_METHOD'] === 'POST') {
    if (!csrf_ok()) { http_response_code(400); exit('Solicitud no válida.'); }
    $do = (string)($_POST['do'] ?? '');
    if ($do === 'version') {
        $v = trim((string)($_POST['version'] ?? ''));
        if (ver_ok($v)) { $c['version'] = $v; if (!in_array($v, $c['versions'], true)) $c['versions'][] = $v; $msg = "La web muestra ahora la versión $v."; } else $err = 'Versión no válida (usa el formato 1.2.0).';
    } elseif ($do === 'addversion') {
        $v = trim((string)($_POST['newversion'] ?? ''));
        if (ver_ok($v)) { if (!in_array($v, $c['versions'], true)) $c['versions'][] = $v; $msg = "Versión $v añadida."; } else $err = 'Versión no válida (usa el formato 1.7.0).';
    } elseif ($do === 'prices') {
        $rows = [];
        foreach ((array)($_POST['from'] ?? []) as $i => $from) {
            $from = trim((string)$from); $p = str_replace(',', '.', trim((string)($_POST['price'][$i] ?? '')));
            if ($from === '' && $p === '') continue;
            if (!ver_ok($from) || !is_numeric($p) || (float)$p < 0) { $err = 'Revisa los precios: versión con formato 1.2.0 y precio numérico.'; break; }
            $rows[] = ['from' => $from, 'price' => round((float)$p, 2)];
        }
        if (!$err) {
            if (!$rows) $err = 'Debe haber al menos un precio.';
            else { usort($rows, fn($a, $b) => version_compare($a['from'], $b['from'])); $c['prices'] = $rows; $msg = 'Precios guardados.'; }
        }
    } elseif ($do === 'links') {
        $store = trim((string)($_POST['appstore'] ?? '')); $orb = trim((string)($_POST['orbita'] ?? '')); $site = trim((string)($_POST['site_url'] ?? ''));
        $okUrl = fn($u) => $u === '' || (bool)preg_match('#^https://[^\s"<>]+$#', $u);
        if (!$okUrl($store) || $store === '' || !$okUrl($orb) || !$okUrl($site) || $site === '') $err = 'Las direcciones deben empezar por https://';
        else { $c['appstore'] = $store; $c['orbita'] = $orb; $c['site_url'] = $site; $msg = 'Enlaces guardados.'; }
    } elseif ($do === 'password') {
        $new = (string)($_POST['new'] ?? '');
        if (!password_verify((string)($_POST['current'] ?? ''), $c['admin_hash'])) $err = 'La contraseña actual no es correcta.';
        elseif (strlen($new) < 10) $err = 'La nueva contraseña debe tener al menos 10 caracteres.';
        elseif ($new !== (string)($_POST['new2'] ?? '')) $err = 'Las contraseñas nuevas no coinciden.';
        else { $c['admin_hash'] = password_hash($new, PASSWORD_DEFAULT); $msg = 'Contraseña cambiada.'; }
    }
    if (!$err && $msg && !save_cfg($c)) { $err = 'No se pudo guardar. Comprueba que la carpeta data/ tenga permisos de escritura.'; $msg = ''; }
}

$meta = read_json(DATA . '/features.json');
$langsMeta = read_json(DATA . '/languages.json');
$versions = all_versions();
if (!in_array($c['version'], $versions, true)) { $versions[] = $c['version']; usort($versions, 'version_compare'); }
$cur = $c['version'];

page_head('Administración');
?>
<header class="adm"><strong>ZarpaFTP · Administración</strong><span><a href="<?= h($siteBase) ?>" target="_blank" rel="noopener">Ver la web</a> · <a href="?salir=1">Salir</a></span></header>
<main class="admin">
<?php if ($msg): ?><p class="ok"><?= h($msg) ?></p><?php endif; ?>
<?php if ($err): ?><p class="err"><?= h($err) ?></p><?php endif; ?>

<section><h2>Versión que muestra la web</h2>
<p>Ahora mismo: <strong><?= h($cur) ?></strong>. Se muestran automáticamente las funciones, los idiomas y el precio que corresponden a esa versión.</p>
<form method="post" class="row"><input type="hidden" name="csrf" value="<?= h($_SESSION['csrf']) ?>"><input type="hidden" name="do" value="version">
<select name="version"><?php foreach ($versions as $v): ?><option<?= $v === $cur ? ' selected' : '' ?>><?= h($v) ?></option><?php endforeach; ?></select>
<button>Aplicar versión</button></form>
<form method="post" class="row"><input type="hidden" name="csrf" value="<?= h($_SESSION['csrf']) ?>"><input type="hidden" name="do" value="addversion">
<input name="newversion" placeholder="Nueva versión, p. ej. 1.7.0" pattern="\d+\.\d+\.\d+"><button class="sec">Añadir a la lista</button></form></section>

<section><h2>Qué muestra cada versión</h2>
<div class="tbl"><table><thead><tr><th>Versión</th><th>Precio</th><th>Funciones nuevas</th><th>Idiomas nuevos</th><th></th></tr></thead><tbody>
<?php foreach ($versions as $v):
    $f = array_filter($meta['features'], fn($x) => $x['since'] === $v);
    $l = array_filter($langsMeta, fn($x) => $x['since'] === $v);
    $fn = array_map(fn($x) => (load_lang('es')['features'][$x['id']][0] ?? $x['id']), $f);
    $ln = array_map(fn($x) => (load_lang($x['code'])['name'] ?? $x['code']), $l);
?><tr<?= $v === $cur ? ' class="cur"' : '' ?>><td><?= h($v) ?><?= $v === $cur ? ' (actual)' : '' ?></td><td><?= h(number_format(price_for($v), 2, ',', '')) ?> €</td>
<td><?= $fn ? h(implode(', ', $fn)) : '—' ?></td><td><?= $ln ? h(implode(', ', $ln)) : '—' ?></td>
<td><a href="<?= h($siteBase) ?>?v=<?= h($v) ?>" target="_blank" rel="noopener">Vista previa</a></td></tr>
<?php endforeach; ?></tbody></table></div>
<p class="hint">Las funciones e idiomas de cada versión se definen en <code>data/features.json</code> y <code>data/languages.json</code> (campo <code>since</code>).</p></section>

<section><h2>Precios</h2>
<p>Cada fila vale “desde esa versión”. El precio de una versión es el de la fila más reciente que no la supere.</p>
<form method="post"><input type="hidden" name="csrf" value="<?= h($_SESSION['csrf']) ?>"><input type="hidden" name="do" value="prices">
<table class="prices"><thead><tr><th>Desde la versión</th><th>Precio (€)</th></tr></thead><tbody>
<?php $rows = $c['prices']; $rows[] = ['from' => '', 'price' => '']; foreach ($rows as $p): ?>
<tr><td><input name="from[]" value="<?= h((string)$p['from']) ?>" placeholder="1.0.0"></td><td><input name="price[]" value="<?= $p['price'] === '' ? '' : h(number_format((float)$p['price'], 2, ',', '')) ?>" placeholder="4,99"></td></tr>
<?php endforeach; ?></tbody></table>
<p class="hint">Deja una fila vacía para quitarla. La última fila vacía sirve para añadir otra.</p><button>Guardar precios</button></form></section>

<section><h2>Enlaces</h2>
<form method="post" class="col"><input type="hidden" name="csrf" value="<?= h($_SESSION['csrf']) ?>"><input type="hidden" name="do" value="links">
<label>Mac App Store<input name="appstore" value="<?= h($c['appstore']) ?>" required></label>
<label>Órbita (vacío = no mostrar la sección “otros proyectos”)<input name="orbita" value="<?= h($c['orbita']) ?>"></label>
<label>Dirección pública de esta web (para canonical e idiomas)<input name="site_url" value="<?= h($c['site_url']) ?>" required></label>
<button>Guardar enlaces</button></form></section>

<section><h2>Cambiar contraseña</h2>
<form method="post" class="col"><input type="hidden" name="csrf" value="<?= h($_SESSION['csrf']) ?>"><input type="hidden" name="do" value="password">
<label>Contraseña actual<input type="password" name="current" autocomplete="current-password" required></label>
<label>Nueva contraseña (mínimo 10 caracteres)<input type="password" name="new" autocomplete="new-password" required></label>
<label>Repite la nueva contraseña<input type="password" name="new2" autocomplete="new-password" required></label>
<button>Cambiar contraseña</button></form></section>
</main></body></html>
<?php
function page_head(string $title): void { ?>
<!DOCTYPE html><html lang="es"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1"><meta name="robots" content="noindex">
<title><?= h($title) ?> — ZarpaFTP</title><meta name="color-scheme" content="light dark">
<style>
:root{--bg:#fff;--fg:#14161a;--mut:#5b6270;--alt:#f4f6fa;--card:#fff;--bd:#e3e7ee;--ac:#3b6ef0}
@media(prefers-color-scheme:dark){:root{--bg:#0e1013;--fg:#eef0f4;--mut:#9aa3b2;--alt:#14171c;--card:#181c22;--bd:#262b33;--ac:#6e93ff}}
*{box-sizing:border-box}body{margin:0;background:var(--alt);color:var(--fg);font:15px/1.55 -apple-system,BlinkMacSystemFont,"SF Pro Text","Segoe UI",system-ui,sans-serif}
a{color:var(--ac)}.adm{display:flex;justify-content:space-between;padding:14px 24px;background:var(--bg);border-bottom:1px solid var(--bd)}
.admin{max-width:900px;margin:24px auto;padding:0 20px}.box{max-width:380px;margin:12vh auto;background:var(--card);border:1px solid var(--bd);border-radius:14px;padding:28px}
section{background:var(--card);border:1px solid var(--bd);border-radius:14px;padding:22px;margin:0 0 18px}h1{margin:0 0 16px;font-size:22px}h2{margin:0 0 10px;font-size:18px}
label{display:block;margin:10px 0;color:var(--mut);font-size:13px}input,select{display:block;width:100%;margin-top:4px;padding:9px 11px;border:1px solid var(--bd);border-radius:9px;background:var(--bg);color:var(--fg);font:inherit}
button{margin-top:10px;background:var(--ac);color:#fff;border:0;border-radius:9px;padding:9px 16px;font:inherit;font-weight:600;cursor:pointer}button.sec{background:transparent;color:var(--ac);border:1px solid var(--bd)}
.row{display:flex;gap:10px;align-items:center;margin-top:10px}.row input,.row select{margin:0;max-width:260px}.row button{margin:0}
.ok{background:#e6f6ea;color:#17692d;padding:10px 14px;border-radius:9px}.err{background:#fdecec;color:#a12222;padding:10px 14px;border-radius:9px}
.tbl{overflow:auto}table{border-collapse:collapse;width:100%}th,td{text-align:left;padding:8px 10px;border-bottom:1px solid var(--bd);vertical-align:top}th{color:var(--mut);font-weight:600;font-size:13px}
tr.cur td{background:color-mix(in srgb,var(--ac) 10%,transparent)}.hint{color:var(--mut);font-size:13px}.prices input{margin:0}code{background:var(--alt);padding:1px 5px;border-radius:5px}
</style></head><body>
<?php }
