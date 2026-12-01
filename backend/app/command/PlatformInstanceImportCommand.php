<?php

declare(strict_types=1);

namespace app\command;

use app\service\install\InstallLockService;
use think\console\Command;
use think\console\input\Argument;
use think\console\Input;
use think\console\Output;
use Throwable;

/**
 * 将已停用 Agent 的统计实例导入 PHP 安装锁。
 */
final class PlatformInstanceImportCommand extends Command
{
    /**
     * 注册由运维提供旧实例文件路径的一次性命令。
     */
    protected function configure(): void
    {
        $this->setName('platform:import-instance')
            ->setDescription('导入旧 Agent 的平台统计实例')
            ->addArgument('file', Argument::REQUIRED, '旧 Agent 的 instance.json 绝对路径');
    }

    /**
     * 只读取旧文件，原子写入安装锁，输出中省略凭证。
     */
    protected function execute(Input $input, Output $output): int
    {
        $path = (string) $input->getArgument('file');
        try {
            $raw = is_file($path) ? @file_get_contents($path, false, null, 0, 65537) : false;
            if (!is_string($raw) || strlen($raw) > 65536) {
                throw new \RuntimeException('PLATFORM_INSTANCE_FILE_UNAVAILABLE');
            }
            $state = self::readState($raw);
            app()->make(InstallLockService::class)->importPlatformState($state);
        } catch (Throwable $error) {
            $message = match ($error->getMessage()) {
                'PLATFORM_INSTANCE_FILE_UNAVAILABLE' => '无法读取指定的实例文件。',
                'PLATFORM_INSTANCE_CONFLICT' => '旧实例与当前安装锁中的实例凭证冲突，请核对后再导入。',
                default => '实例文件无效或安装锁无法写入。',
            };
            $output->writeln('<error>' . $message . '</error>');

            return 1;
        }

        $output->writeln('<info>已导入平台统计实例。</info>');

        return 0;
    }

    /**
     * 校验旧格式，只提取 PHP 心跳需要的字段和关闭状态。
     *
     * @return array<string, mixed>
     */
    private static function readState(string $raw): array
    {
        $document = json_decode($raw, true, 16, JSON_THROW_ON_ERROR);
        $id = $document['instance_id'] ?? null;
        $token = $document['token'] ?? null;
        $secret = $document['activation_secret'] ?? null;
        $disabled = $document['disabled'] ?? null;
        if (($document['schema_version'] ?? null) !== 1
            || !is_string($id) || preg_match('/^[0-9a-f]{8}-[0-9a-f]{4}-[1-8][0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$/D', $id) !== 1
            || !is_string($token) || preg_match('/^[!-~]{0,4096}$/D', $token) !== 1
            || !is_string($secret) || preg_match('/^(?:[A-Za-z0-9_-]{43})?$/D', $secret) !== 1
            || !is_bool($disabled)) {
            throw new \RuntimeException('PLATFORM_INSTANCE_INVALID');
        }

        $state = [
            'instance_id' => $id,
            'token' => $token,
            'activation_secret' => $token === '' ? $secret : '',
            'disabled' => $disabled,
        ];
        if (is_int($document['report']['last_success_at'] ?? null)) {
            $state['last_report_at'] = $document['report']['last_success_at'];
        }
        if (is_int($document['report']['next_after'] ?? null)) {
            $state['next_report_after'] = $document['report']['next_after'];
        }
        foreach (['backend_php', 'admin_web', 'uniapp', 'wechat_miniapp'] as $type) {
            $lastSeen = $document['components'][$type] ?? null;
            if (is_int($lastSeen) && $lastSeen > 0) {
                $state['components'][$type] = $lastSeen;
            }
        }

        return $state;
    }
}
