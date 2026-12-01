<?php

declare(strict_types=1);

namespace app\cron;

use mall_base\log\Logger;
use Throwable;

class CronManager
{
    protected int $onlyWorkerId;

    /** 初始化允许注册定时任务的 Worker 编号。 */
    public function __construct()
    {
        $this->onlyWorkerId = $this->configuredOnlyWorkerId();
    }

    /** 已安装且启用定时任务时，在指定 Worker 中注册任务。 */
    public function boot(int $workerId, callable $runInSandbox): void
    {
        if ($workerId !== $this->onlyWorkerId) {
            return;
        }
        if (!$this->isInstalled()) {
            $this->logger()?->withData(['worker_id' => $workerId])->info('Cron skipped before install');

            return;
        }
        if (!$this->cronEnabled()) {
            $this->logger()?->withData(['worker_id' => $workerId])->info('Cron disabled by env');

            return;
        }

        $log = $this->logger()?->withData(['worker_id' => $workerId]);
        $log?->success('CronManager boot');

        foreach ($this->tasks() as $taskDefinition) {
            $taskClass = is_string($taskDefinition) ? $taskDefinition : get_debug_type($taskDefinition);
            try {
                /** @var CronTaskInterface $task */
                $task = $this->resolveTask($taskDefinition);
                $task->register($runInSandbox);
                $log?->withData(['task' => $taskClass])->success('Task registered');
            } catch (Throwable $exception) {
                $log?->withData(['task' => $taskClass])->exception($exception, 'Task register failed');
            }
        }
    }

    protected function configuredOnlyWorkerId(): int
    {
        return (int) config('cron.only_worker_id', 0);
    }

    protected function logger(): ?Logger
    {
        return Logger::instance('Cron', static::class);
    }

    protected function cronEnabled(): bool
    {
        return (bool) config('cron.enable');
    }

    /** @return array<int,mixed> */
    protected function tasks(): array
    {
        return (array) config('cron.tasks', []);
    }

    protected function resolveTask(mixed $task): CronTaskInterface
    {
        if ($task instanceof CronTaskInterface) {
            return $task;
        }
        if (!is_string($task) || $task === '') {
            throw new \InvalidArgumentException('CRON_TASK_INVALID');
        }
        $resolved = app()->make($task);
        if (!$resolved instanceof CronTaskInterface) {
            throw new \InvalidArgumentException('CRON_TASK_INVALID');
        }

        return $resolved;
    }

    protected function isInstalled(): bool
    {
        return is_file(runtime_path() . 'install' . DIRECTORY_SEPARATOR . 'install.lock');
    }
}
