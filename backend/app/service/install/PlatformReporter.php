<?php

declare(strict_types=1);

namespace app\service\install;

use Closure;
use mall_base\log\Logger;
use Throwable;

/**
 * 将安装登记和低频使用统计从 PHP 直接上报给 Platform。
 */
final class PlatformReporter
{
    private const BASE_URL = 'https://platform.gosowong.cn';
    private const REPORT_INTERVAL = 86400;
    private const RETRY_INTERVAL = 300;
    private const COMPONENT_ACTIVE_WINDOW = 1296000;
    private const COMPONENTS = ['backend_php', 'admin_web', 'uniapp', 'wechat_miniapp'];

    /**
     * 允许测试替换网络传输、时钟和版本来源。
     *
     * @param null|Closure(string, array, array): array $transport
     * @param null|Closure(): int $clock
     * @param null|Closure(): ?array $release
     */
    public function __construct(
        private readonly InstallLockService $lock,
        private readonly ?Closure $transport = null,
        private readonly ?Closure $clock = null,
        private readonly ?Closure $release = null,
    ) {
    }

    /**
     * 记录活跃端并在到期时向 Platform 上报一次。
     */
    public function tick(string $componentType = 'backend_php'): void
    {
        try {
            if (!$this->lock->isInstalled() || ($this->lock->getPlatformState()['disabled'] ?? false)) {
                return;
            }

            $now = $this->clock === null ? time() : ($this->clock)();
            if (in_array($componentType, self::COMPONENTS, true)) {
                $this->lock->markPlatformComponentSeen($componentType, $now);
            }
            if (!$this->lock->reservePlatformReportWindow($now, self::RETRY_INTERVAL)) {
                return;
            }

            $state = $this->lock->getPlatformState();
            $release = $this->release === null ? app()->make(InstallService::class)->getReleaseInfo() : ($this->release)();
            if (($state['disabled'] ?? false) || !is_string($release['version'] ?? null)) {
                return;
            }

            $fields = [
                'app_version' => array_filter($release, static fn(mixed $field): bool => $field !== null && $field !== []),
                'environment' => [
                    'php_version' => PHP_VERSION,
                    'db_driver' => (string) config('database.default', 'mysql'),
                    'os' => PHP_OS_FAMILY,
                    'arch' => php_uname('m'),
                    'timezone' => date_default_timezone_get(),
                ],
            ];

            if (empty($state['token'])) {
                $state = $this->activate($state, $fields);
                if ($state === null) {
                    $this->recordFailure('activate_failed', $now);
                    return;
                }
            }

            $components = array_values(array_filter(
                $this->lock->getActivePlatformComponents($now, self::COMPONENT_ACTIVE_WINDOW, $release['version']),
                static fn(array $component): bool => in_array($component['type'], self::COMPONENTS, true),
            ));
            $data = $this->post('/api/v1/telemetry/heartbeat', $fields + [
                'heartbeat_id' => $this->uuid(hash('sha256', $state['instance_id'] . ':' . gmdate('Y-m-d', $now), true)),
                'components' => $components,
            ], ['Authorization: Bearer ' . $state['token']]);

            if (($data['accepted'] ?? false) !== true) {
                $this->recordFailure('heartbeat_rejected', $now);
                return;
            }

            $this->lock->savePlatformState([
                'last_report_at' => $now,
                'next_report_after' => $now + self::REPORT_INTERVAL,
                'last_report_error' => '',
                'last_report_error_at' => 0,
            ]);
        } catch (Throwable) {
            Logger::instance()->debug('平台实例统计跳过', ['code' => 'PLATFORM_REPORT_SKIPPED']);
        }
    }

    /**
     * 在发起登记前持久化实例 ID 和激活凭证，超时重试时沿用原值。
     *
     * @return array<string, mixed>|null
     */
    private function activate(array $state, array $fields): ?array
    {
        if (empty($state['activation_secret'])) {
            $state = $this->lock->savePlatformState([
                'instance_id' => $state['instance_id'] ?? $this->uuid(random_bytes(16)),
                'activation_secret' => rtrim(strtr(base64_encode(random_bytes(32)), '+/', '-_'), '='),
            ]);
        }
        $fields['environment']['install_source'] = 'github';
        $data = $this->post('/api/v1/telemetry/activate', $fields + [
            'app_code' => 'mallbase',
            'instance_id' => $state['instance_id'],
            'activation_secret' => $state['activation_secret'],
        ]);
        $token = $data['token'] ?? null;
        if (($data['instance_id'] ?? null) !== $state['instance_id']
            || !is_string($token) || preg_match('/^[!-~]{1,4096}$/D', $token) !== 1) {
            return null;
        }

        // 确认心跳失败时仍保留令牌，下一次直接续报。
        return $this->lock->savePlatformState(['token' => $token, 'activation_secret' => '']);
    }

    /**
     * 写入稳定错误码，沿用已预留的重试时间。
     */
    private function recordFailure(string $code, int $now): void
    {
        $this->lock->savePlatformState([
            'last_report_error' => $code,
            'last_report_error_at' => $now,
        ]);
    }

    /**
     * 向固定的 HTTPS 平台地址发送 JSON，返回响应的数据节点。
     */
    private function post(string $path, array $payload, array $headers = []): array
    {
        if ($this->transport !== null) {
            return ($this->transport)($path, $payload, $headers);
        }
        if (!function_exists('curl_init')) {
            return [];
        }

        $body = json_encode($payload, JSON_THROW_ON_ERROR);
        $request = curl_init(self::BASE_URL . $path);
        if ($request === false) {
            return [];
        }

        try {
            curl_setopt_array($request, [
                CURLOPT_POST => true,
                CURLOPT_POSTFIELDS => $body,
                CURLOPT_HTTPHEADER => ['Content-Type: application/json', 'Accept: application/json', ...$headers],
                CURLOPT_RETURNTRANSFER => true,
                CURLOPT_CONNECTTIMEOUT_MS => 2000,
                CURLOPT_TIMEOUT_MS => 5000,
            ]);
            $response = curl_exec($request);
            $status = (int) curl_getinfo($request, CURLINFO_RESPONSE_CODE);
        } finally {
            curl_close($request);
        }
        if (!is_string($response) || $status < 200 || $status >= 300) {
            return [];
        }

        $decoded = json_decode($response, true, 16);

        return is_array($decoded['data'] ?? null) ? $decoded['data'] : [];
    }

    /**
     * 将 16 字节输入格式化为 Platform 接受的 UUID。
     */
    private function uuid(string $bytes): string
    {
        $bytes[6] = chr((ord($bytes[6]) & 0x0f) | 0x40);
        $bytes[8] = chr((ord($bytes[8]) & 0x3f) | 0x80);
        $hex = bin2hex(substr($bytes, 0, 16));

        return implode('-', [substr($hex, 0, 8), substr($hex, 8, 4), substr($hex, 12, 4), substr($hex, 16, 4), substr($hex, 20)]);
    }
}
