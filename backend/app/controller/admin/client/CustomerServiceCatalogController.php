<?php

declare(strict_types=1);

namespace app\controller\admin\client;

use app\service\admin\client\CustomerServiceCatalogService;
use mall_base\base\BaseController;
use think\Response;

/**
 * 客服连接器完整配置清单。
 *
 * @extends BaseController<CustomerServiceCatalogService>
 */
final class CustomerServiceCatalogController extends BaseController
{
    protected string $serviceClass = CustomerServiceCatalogService::class;

    public function catalog(): Response
    {
        return $this->success($this->service()->catalog(), '获取客服连接器清单成功')
            ->header([
                'Cache-Control' => 'no-store',
                'Pragma' => 'no-cache',
                'X-Content-Type-Options' => 'nosniff',
            ]);
    }
}
