<?php

declare(strict_types=1);

namespace Tests\Feature\Wechat;

use app\service\client\WechatAppFactory;
use app\service\client\WechatService;
use app\service\sms\SmsService;
use app\service\SystemSettingService;
use mall_base\exception\BusinessException;
use PHPUnit\Framework\Attributes\DataProvider;
use PHPUnit\Framework\Attributes\PreserveGlobalState;
use PHPUnit\Framework\Attributes\RunTestsInSeparateProcesses;
use PHPUnit\Framework\TestCase;
use Swoole\Coroutine;
use Swoole\Runtime;
use Symfony\Component\Cache\Adapter\ArrayAdapter;
use Symfony\Component\Cache\Psr16Cache;
use Symfony\Component\HttpClient\DecoratorTrait;
use Symfony\Component\HttpClient\HttpClient;
use Symfony\Component\HttpClient\NativeHttpClient;
use Symfony\Contracts\HttpClient\HttpClientInterface;
use Symfony\Contracts\HttpClient\ResponseInterface;
use think\App;
use think\Log;

#[RunTestsInSeparateProcesses]
#[PreserveGlobalState(false)]
final class MiniAppTransportTest extends TestCase
{
    /** 每种 hook 在独立 PHP 进程中运行，避免改变 PHPUnit 进程全局状态。 */
    public static function transports(): array
    {
        return [['plain'], ['native'], ['compat']];
    }

    /** 通过真实 SDK 和回环 HTTP 服务核验登录、手机号兑换和上游失败脱敏。 */
    #[DataProvider('transports')]
    public function testSdkUsesTheSelectedTransportAndPreservesLoginErrors(string $mode): void
    {
        $hookName = $mode === 'compat' ? 'SWOOLE_HOOK_CURL' : 'SWOOLE_HOOK_NATIVE_CURL';
        if ($mode !== 'plain' && (!extension_loaded('swoole') || !defined($hookName))) {
            self::markTestSkipped("当前 PHP 环境未提供 {$hookName}。");
        }
        $app = new App(dirname(__DIR__, 3));
        $app->initialize();
        $settings = $this->createStub(SystemSettingService::class);
        $settings->method('getSystemSetting')->willReturnMap([
            ['wechat_mini_appid', '', 'fixture-app'], ['wechat_mini_secret', '', 'fixture-secret'],
        ]);
        $app->instance(SystemSettingService::class, $settings);
        $messages = [];
        $logger = $this->createStub(Log::class);
        $logger->method('error')->willReturnCallback(static function ($message, array $context) use (&$messages): void {
            $messages[] = [$message, $context];
        });
        $app->instance('log', $logger);

        $server = proc_open([PHP_BINARY, '-S', '127.0.0.1:0', __DIR__ . '/miniapp-upstream.php'], [
            0 => ['pipe', 'r'], 1 => ['pipe', 'w'], 2 => ['pipe', 'w'],
        ], $pipes);
        self::assertIsResource($server);
        try {
            stream_set_timeout($pipes[2], 5);
            self::assertSame(1, preg_match('~http://127\.0\.0\.1:\d+~', (string) fgets($pipes[2]), $match));
            $run = function () use ($mode, $match, $server, &$messages): void {
                $mini = (new WechatAppFactory())->miniApp();
                $expected = $mode === 'compat' ? NativeHttpClient::class : HttpClient::create()::class;
                self::assertInstanceOf($expected, $mini->getHttpClient());
                $mini->setCache(new Psr16Cache(new ArrayAdapter()));
                $mini->setHttpClient(new LocalWechatTransport($mini->getHttpClient(), $match[0]));
                $factory = $this->createStub(WechatAppFactory::class);
                $factory->method('miniApp')->willReturn($mini);
                $service = new WechatService($factory, $this->createStub(SmsService::class));
                $login = new \ReflectionMethod($service, 'miniappCodeToSession');
                $phone = new \ReflectionMethod($service, 'miniappFetchPhoneNumber');
                self::assertSame('fixture-openid', $login->invoke($service, 'fixture-login')['openid']);
                self::assertSame('13000000000', $phone->invoke($service, 'fixture-phone'));
                try {
                    $login->invoke($service, 'fixture-invalid');
                    self::fail('无效 code 应保留现有微信错误提示');
                } catch (BusinessException $e) {
                    self::assertStringContainsString('errcode:40029', $e->getMessage());
                }

                foreach ([
                    [$login, '微信登录失败,请稍后再试'],
                    [$phone, '获取手机号失败,请稍后再试'],
                ] as [$method, $hint]) {
                    foreach (['fixture-html', 'fixture-invalid-json'] as $code) {
                        try {
                            $method->invoke($service, $code);
                            self::fail('上游响应无法解析时须返回业务错误');
                        } catch (BusinessException $e) {
                            self::assertSame($hint, $e->getMessage());
                            self::assertNull($e->getPrevious());
                        }
                    }
                }

                $this->stopUpstream($server);
                foreach ([[$login, 'fixture-login', '微信登录失败,请稍后再试'], [$phone, 'fixture-phone', '获取手机号失败,请稍后再试']] as [$method, $code, $hint]) {
                    try {
                        $method->invoke($service, $code);
                        self::fail('连接中断须返回业务错误');
                    } catch (BusinessException $e) {
                        self::assertSame($hint, $e->getMessage());
                    }
                }
                $logged = json_encode($messages, JSON_THROW_ON_ERROR | JSON_UNESCAPED_UNICODE | JSON_UNESCAPED_SLASHES);
                foreach (['codeToSession', 'getPhoneNumber'] as $operation) {
                    $operationCodes = [];
                    foreach ($messages as [$message, $context]) {
                        if (str_contains($message, "小程序 {$operation} 请求失败")) {
                            $operationCodes[] = $context['code'] ?? null;
                        }
                    }
                    self::assertSame([
                        'WECHAT_UPSTREAM_RESPONSE_INVALID',
                        'WECHAT_UPSTREAM_RESPONSE_INVALID',
                        'WECHAT_UPSTREAM_TRANSPORT_FAILED',
                    ], $operationCodes);
                }
                foreach ([$match[0], 'fixture-secret', 'fixture-login', 'fixture-phone', 'fixture-token', 'fixture-html', 'fixture-invalid-json'] as $secret) {
                    self::assertStringNotContainsString($secret, $logged);
                }
            };
            if ($mode === 'plain') {
                $run();
            } else {
                $flag = constant($hookName);
                Runtime::enableCoroutine($flag);
                if (!(Runtime::getHookFlags() & $flag)) {
                    self::markTestSkipped("当前 Swoole 构建未启用 {$hookName}。");
                }
                $failure = null;
                Coroutine\run(static function () use ($run, &$failure): void {
                    try {
                        $run();
                    } catch (\Throwable $exception) {
                        $failure = $exception;
                    }
                });
                if ($failure !== null) {
                    throw $failure;
                }
            }
        } finally {
            $this->stopUpstream($server);
            foreach ($pipes as $pipe) {
                fclose($pipe);
            }
            proc_close($server);
        }
    }

    /** 在有限时间内关闭本测试启动的子进程，释放回环端口后再验证连接失败。 */
    private function stopUpstream($server): void
    {
        foreach ([15, 9] as $signal) {
            if (!proc_get_status($server)['running']) {
                return;
            }
            proc_terminate($server, $signal);
            $deadline = microtime(true) + 2;
            while (proc_get_status($server)['running'] && microtime(true) < $deadline) {
                usleep(10000);
            }
        }
        self::assertFalse(proc_get_status($server)['running'], '测试用 HTTP 子进程未及时退出');
    }
}

/** 把 SDK 的相对路径和 token 接口使用的绝对 URL 都定向到同一回环端口。 */
final class LocalWechatTransport implements HttpClientInterface
{
    use DecoratorTrait;

    /** 保留真实传输和 SDK 默认头，只替换主机与连接超时。 */
    public function __construct(HttpClientInterface $client, private readonly string $base)
    {
        $this->client = $client->withOptions(['no_proxy' => '127.0.0.1', 'max_duration' => 3]);
    }

    /** 始终向隔离夹具请求，包括 SDK 内部写死域名的 access token 请求。 */
    public function request(string $method, string $url, array $options = []): ResponseInterface
    {
        $path = ltrim((string) parse_url($url, PHP_URL_PATH), '/');
        return $this->client->request($method, $this->base . '/' . $path, $options);
    }
}
