<?php

declare(strict_types=1);

namespace Tests\Unit\Middleware;

use app\middleware\admin\RequestLockMiddleware;
use mall_base\exception\BusinessException;
use PHPUnit\Framework\TestCase;
use think\Request;
use think\Response;

final class RequestLockMiddlewareTest extends TestCase
{
    /** 管理端写请求仍使用通用重复提交检查。 */
    public function testRepeatedWriteIsBlockedBeforeCallingHandler(): void
    {
        $request = (new Request())->setMethod('POST')->setPathinfo('admin/api/goods/create');
        $middleware = $this->getMockBuilder(RequestLockMiddleware::class)
            ->onlyMethods(['getLockKey', 'acquireLock'])
            ->getMock();
        $middleware->expects(self::once())->method('getLockKey')->with($request)->willReturn('test-lock');
        $middleware->expects(self::once())->method('acquireLock')->with('test-lock')->willReturn(false);

        $this->expectException(BusinessException::class);
        $this->expectExceptionCode(429);
        $middleware->handle($request, static function (): Response {
            self::fail('重复写请求仍然调用了实际处理器');
        });
    }

    /** 管理端读请求直接进入业务处理器。 */
    public function testReadRequestDoesNotAcquireLock(): void
    {
        $request = (new Request())->setMethod('GET')->setPathinfo('admin/api/goods/list');
        $middleware = $this->getMockBuilder(RequestLockMiddleware::class)
            ->onlyMethods(['acquireLock'])
            ->getMock();
        $middleware->expects(self::never())->method('acquireLock');

        $response = $middleware->handle($request, static function (): Response {
            return Response::create('ok', 'html', 200);
        });
        $this->assertSame(200, $response->getCode());
    }
}
