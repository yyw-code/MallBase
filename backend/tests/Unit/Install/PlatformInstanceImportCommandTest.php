<?php

declare(strict_types=1);

namespace Tests\Unit\Install;

use app\command\PlatformInstanceImportCommand;
use app\service\install\InstallLockService;
use PHPUnit\Framework\Attributes\PreserveGlobalState;
use PHPUnit\Framework\Attributes\RunInSeparateProcess;
use PHPUnit\Framework\TestCase;
use think\App;
use think\console\Input;
use think\console\Output;

final class PlatformInstanceImportCommandTest extends TestCase
{
    /** 实际执行命令并验证旧凭证、关闭状态及重复导入行为。 */
    #[RunInSeparateProcess]
    #[PreserveGlobalState(false)]
    public function testImportsExistingIdentityWithoutPrintingCredentials(): void
    {
        $backend = dirname(__DIR__, 3);
        require_once $backend . '/vendor/topthink/framework/src/helper.php';
        $app = new App($backend);
        $directory = sys_get_temp_dir() . '/mallbase-instance-import-' . bin2hex(random_bytes(8));
        mkdir($directory, 0700);
        $lock = new InstallLockService($directory . '/install.lock');
        $app->instance(InstallLockService::class, $lock);
        $command = new PlatformInstanceImportCommand();
        $command->setApp($app);
        $legacyFile = $directory . '/instance.json';

        try {
            $lock->writeInstalledLock();
            $lock->savePlatformState(['disabled' => true, 'components' => ['admin_web' => 120]]);
            $legacy = [
                'schema_version' => 1,
                'instance_id' => '11111111-1111-4111-8111-111111111111',
                'token' => 'fixture-secret-token',
                'activation_secret' => '',
                'disabled' => false,
                'components' => ['admin_web' => 110, 'wechat_miniapp' => 140, 'agent' => 100],
                'report' => ['next_after' => 200, 'last_success_at' => 90],
            ];
            file_put_contents($legacyFile, json_encode($legacy, JSON_THROW_ON_ERROR));
            $output = new Output('buffer');
            self::assertSame(0, $command->run(new Input([$legacyFile]), $output));
            self::assertStringNotContainsString($legacy['token'], $output->fetch());
            $state = $lock->getPlatformState();
            self::assertSame($legacy['instance_id'], $state['instance_id']);
            self::assertSame($legacy['token'], $state['token']);
            self::assertTrue($state['disabled']);
            self::assertSame(200, $state['next_report_after']);
            self::assertSame(['admin_web' => 120, 'wechat_miniapp' => 140], $state['components']);

            $lock->savePlatformState(['next_report_after' => 400]);
            self::assertSame(0, $command->run(new Input([$legacyFile]), new Output('buffer')));
            self::assertSame(400, $lock->getPlatformState()['next_report_after']);

            $legacy['instance_id'] = '22222222-2222-4222-8222-222222222222';
            file_put_contents($legacyFile, json_encode($legacy, JSON_THROW_ON_ERROR));
            self::assertSame(1, $command->run(new Input([$legacyFile]), new Output('buffer')));
            self::assertSame($state['instance_id'], $lock->getPlatformState()['instance_id']);

            file_put_contents($legacyFile, '[]');
            self::assertSame(1, $command->run(new Input([$legacyFile]), new Output('buffer')));
        } finally {
            @unlink($legacyFile);
            @unlink($directory . '/install.lock');
            @unlink($directory . '/.install.lock.guard');
            @rmdir($directory);
        }
    }
}
