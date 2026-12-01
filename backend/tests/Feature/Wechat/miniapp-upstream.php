<?php

declare(strict_types=1);

// 微信 SDK 传输测试专用 HTTP 夹具，仅接受回环请求和固定测试凭据。
if (PHP_SAPI !== 'cli-server' || ($_SERVER['REMOTE_ADDR'] ?? '') !== '127.0.0.1') {
    exit;
}

$path = parse_url($_SERVER['REQUEST_URI'], PHP_URL_PATH);
$hasCredentials = ($_GET['appid'] ?? '') === 'fixture-app' && ($_GET['secret'] ?? '') === 'fixture-secret';
$hasAgent = str_contains($_SERVER['HTTP_USER_AGENT'] ?? '', 'easywechat-sdk/');
$reply = ['errcode' => -1, 'errmsg' => 'invalid fixture request'];
$code = null;
if ($hasAgent && $hasCredentials && $path === '/sns/jscode2session') {
    $code = $_GET['js_code'] ?? '';
    $reply = $code === 'fixture-login'
        ? ['openid' => 'fixture-openid', 'session_key' => 'fixture-session']
        : ['errcode' => 40029, 'errmsg' => 'invalid code fixture-secret'];
} elseif ($hasAgent && $hasCredentials && $path === '/cgi-bin/token') {
    $reply = ['access_token' => 'fixture-token', 'expires_in' => 3600];
} elseif ($hasAgent && $path === '/wxa/business/getuserphonenumber' && ($_GET['access_token'] ?? '') === 'fixture-token') {
    $body = json_decode(file_get_contents('php://input'), true);
    $code = $body['code'] ?? '';
    if ($code === 'fixture-phone') {
        $reply = ['errcode' => 0, 'phone_info' => ['purePhoneNumber' => '13000000000']];
    }
}
if ($code === 'fixture-html') {
    header('Content-Type: text/html');
    echo '<html><body>Upstream error</body></html>';
    return;
}
header('Content-Type: application/json');
echo $code === 'fixture-invalid-json' ? '{"errcode":' : json_encode($reply, JSON_THROW_ON_ERROR);
