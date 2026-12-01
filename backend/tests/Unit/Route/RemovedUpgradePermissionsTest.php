<?php

declare(strict_types=1);

namespace Tests\Unit\Route;

use app\command\SyncPermissions;
use PHPUnit\Framework\Attributes\PreserveGlobalState;
use PHPUnit\Framework\Attributes\RunInSeparateProcess;
use PHPUnit\Framework\TestCase;
use think\App;

final class RemovedUpgradePermissionsTest extends TestCase
{
    /** 从真实路由配置生成权限同步计划，验证旧升级权限会被移除。 */
    #[RunInSeparateProcess]
    #[PreserveGlobalState(false)]
    public function testSyncPlansToRemoveFormerUpgradePermissions(): void
    {
        $root = dirname(__DIR__, 3);
        require_once $root . '/vendor/topthink/framework/src/helper.php';
        $app = new App($root);
        $app->config->set(require $root . '/config/permissions.php', 'permissions');

        $command = new class extends SyncPermissions {
            /**
             * 用已有权限夹具计算同步计划，避免连接数据库。
             *
             * @return list<string>
             */
            public function removedPermissionCodes(): array
            {
                $this->loadBaseMenus();
                $this->loadAppRoutes();
                $this->syncDbPermissions = [
                    'SystemUpgrade' => ['id' => 1],
                    'SystemUpgradeJobCreate' => ['id' => 2],
                    'SystemAdminList' => ['id' => 3],
                ];
                $this->dbPermissions = $this->syncDbPermissions + [
                    'CustomPermission' => ['id' => 4],
                ];
                $this->compareData();

                return $this->toDelete;
            }
        };
        $command->setApp($app);

        self::assertSame(['SystemUpgrade', 'SystemUpgradeJobCreate'], $command->removedPermissionCodes());
    }
}
