<?php

declare(strict_types=1);

namespace Tests\Unit\Cron;

use app\cron\CronManager;
use app\cron\CronTaskInterface;
use Closure;
use PHPUnit\Framework\TestCase;

final class CronManagerTest extends TestCase
{
    /** 指定 Worker 中注册的任务仍通过现有沙箱执行。 */
    public function testRegisteredTaskExecutesThroughWorkerSandbox(): void
    {
        $scheduledCallback = null;
        $task = $this->createMock(CronTaskInterface::class);
        $task->expects(self::once())->method('register')->willReturnCallback(
            static function (callable $runInSandbox) use (&$scheduledCallback): void {
                $scheduledCallback = Closure::fromCallable($runInSandbox);
            }
        );

        $runningInsideSandbox = false;
        $sandbox = static function (callable $callback) use (&$runningInsideSandbox): void {
            $runningInsideSandbox = true;
            $callback();
        };
        $manager = $this->getMockBuilder(CronManager::class)
            ->onlyMethods(['configuredOnlyWorkerId', 'logger', 'isInstalled', 'cronEnabled', 'tasks'])
            ->disableOriginalConstructor()
            ->getMock();
        $manager->method('configuredOnlyWorkerId')->willReturn(0);
        $manager->method('logger')->willReturn(null);
        $manager->method('isInstalled')->willReturn(true);
        $manager->method('cronEnabled')->willReturn(true);
        $manager->method('tasks')->willReturn([$task]);
        $manager->__construct();

        $manager->boot(1, $sandbox);
        self::assertNull($scheduledCallback);
        $manager->boot(0, $sandbox);
        self::assertInstanceOf(Closure::class, $scheduledCallback);
        self::assertFalse($runningInsideSandbox);

        $executed = false;
        $scheduledCallback(static function () use (&$executed, &$runningInsideSandbox): void {
            self::assertTrue($runningInsideSandbox);
            $executed = true;
        });
        self::assertTrue($executed);
    }
}
