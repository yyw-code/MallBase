<?php

declare(strict_types=1);

namespace Tests\Unit\Install;

use app\service\install\InstallLockService;
use app\service\install\PlatformReporter;
use PHPUnit\Framework\Attributes\PreserveGlobalState;
use PHPUnit\Framework\Attributes\RunTestsInSeparateProcesses;
use PHPUnit\Framework\TestCase;
use think\App;

#[RunTestsInSeparateProcesses]
#[PreserveGlobalState(false)]
final class PlatformReporterTest extends TestCase
{
    private const INSTANCE_ID = '11111111-1111-4111-8111-111111111111';
    private const INITIAL_TIME = 1_800_000_000;

    private string $lockPath;
    private InstallLockService $lock;
    private int $now;

    protected function setUp(): void
    {
        parent::setUp();
        $backend = dirname(__DIR__, 3);
        require_once $backend . '/vendor/topthink/framework/src/helper.php';
        $app = new App($backend);
        $app->config->set(['default' => 'mysql'], 'database');
        $this->lockPath = sys_get_temp_dir() . '/mallbase-platform-report-' . bin2hex(random_bytes(8)) . '.lock';
        $this->lock = new InstallLockService($this->lockPath);
        $this->now = self::INITIAL_TIME;
    }

    protected function tearDown(): void
    {
        @unlink($this->lockPath);
        @unlink(dirname($this->lockPath) . '/.' . basename($this->lockPath) . '.guard');
        parent::tearDown();
    }

    /** 未安装和主动关闭的实例不联网。 */
    public function testUninstalledAndDisabledInstancesDoNotReport(): void
    {
        $reporter = $this->reporter(static function (): array {
            self::fail('Unexpected Platform request');
        });
        $reporter->tick();
        $this->lock->writeInstalledLock();
        $this->lock->savePlatformState(['disabled' => true]);
        $reporter->tick('admin_web');

        self::assertSame(['disabled' => true], $this->lock->getPlatformState());
    }

    /** 登记失败后重试沿用实例身份，再确认首次心跳。 */
    public function testActivationRetriesWithTheSameIdentityThenConfirms(): void
    {
        $this->lock->writeInstalledLock();
        $calls = [];
        $reporter = $this->reporter(static function (string $path, array $payload, array $headers) use (&$calls): array {
            $calls[] = [$path, $payload, $headers];
            if (count($calls) === 1) {
                return [];
            }

            return str_ends_with($path, '/activate')
                ? ['instance_id' => $payload['instance_id'], 'token' => 'instance-token']
                : ['accepted' => true];
        });
        $reporter->tick('admin_web');
        $this->now += 299;
        $reporter->tick('wechat_miniapp');
        self::assertCount(1, $calls);
        $this->now++;
        $reporter->tick('uniapp');
        self::assertCount(3, $calls);
        self::assertSame('/api/v1/telemetry/activate', $calls[0][0]);
        self::assertSame($calls[0][1], $calls[1][1]);
        self::assertMatchesRegularExpression('/^[A-Za-z0-9_-]{43}$/', $calls[0][1]['activation_secret']);
        self::assertSame(['version' => '1.1.0'], $calls[0][1]['app_version']);
        self::assertSame('/api/v1/telemetry/heartbeat', $calls[2][0]);
        self::assertSame(['Authorization: Bearer instance-token'], $calls[2][2]);
        self::assertSame(['admin_web', 'wechat_miniapp', 'uniapp'], array_column($calls[2][1]['components'], 'type'));
        self::assertSame($calls[0][1]['instance_id'], $this->lock->getPlatformState()['instance_id']);
        self::assertSame('', $this->lock->getPlatformState()['activation_secret']);
        self::assertSame($this->now + 86400, $this->lock->getPlatformState()['next_report_after']);
    }

    /** 已有实例跳过登记，失败重试使用同一心跳 ID，过期和 Agent 端不计入各端活跃。 */
    public function testImportedInstanceResumesHeartbeatWithoutNewInstallation(): void
    {
        $this->lock->writeInstalledLock();
        $this->lock->importPlatformState([
            'instance_id' => self::INSTANCE_ID,
            'token' => 'existing-token',
            'components' => [
                'agent' => $this->now,
                'uniapp' => $this->now - 1296001,
            ],
        ]);
        $calls = [];
        $reporter = $this->reporter(static function (string $path, array $payload, array $headers) use (&$calls): array {
            $calls[] = [$path, $payload, $headers];

            return ['accepted' => count($calls) > 1];
        });
        $reporter->tick('backend_php');
        self::assertSame('heartbeat_rejected', $this->lock->getPlatformState()['last_report_error']);
        $this->now += 300;
        $reporter->tick('admin_web');
        $reporter->tick('wechat_miniapp');

        self::assertCount(2, $calls);
        self::assertSame('/api/v1/telemetry/heartbeat', $calls[0][0]);
        self::assertSame('/api/v1/telemetry/heartbeat', $calls[1][0]);
        self::assertSame($calls[0][1]['heartbeat_id'], $calls[1][1]['heartbeat_id']);
        self::assertSame(['Authorization: Bearer existing-token'], $calls[1][2]);
        self::assertSame(['backend_php', 'admin_web'], array_column($calls[1][1]['components'], 'type'));
        self::assertSame(self::INSTANCE_ID, $this->lock->getPlatformState()['instance_id']);
        self::assertSame($this->now, $this->lock->getPlatformState()['last_report_at']);
    }

    /** 已取得令牌后，即使确认请求失败，也只重试心跳。 */
    public function testConfirmationFailureKeepsTokenForRetry(): void
    {
        $this->lock->writeInstalledLock();
        $paths = [];
        $reporter = $this->reporter(static function (string $path, array $payload) use (&$paths): array {
            $paths[] = $path;

            return count($paths) === 1
                ? ['instance_id' => $payload['instance_id'], 'token' => 'instance-token']
                : ['accepted' => count($paths) === 3];
        });
        $reporter->tick();
        self::assertSame('instance-token', $this->lock->getPlatformState()['token']);
        $this->now += 300;
        $reporter->tick();

        self::assertSame([
            '/api/v1/telemetry/activate',
            '/api/v1/telemetry/heartbeat',
            '/api/v1/telemetry/heartbeat',
        ], $paths);
    }

    /** 构造注入模拟 HTTP 响应和时钟的上报服务。 */
    private function reporter(\Closure $transport): PlatformReporter
    {
        return new PlatformReporter(
            $this->lock,
            $transport,
            fn (): int => $this->now,
            static fn (): array => ['version' => '1.1.0'],
        );
    }
}
