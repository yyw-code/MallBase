<?php

declare(strict_types=1);

namespace Tests\Unit\Service\Admin\Client;

use app\service\admin\client\CustomerServiceCatalogService;
use mall_base\exception\BusinessException;
use PHPUnit\Framework\TestCase;

final class CustomerServiceCatalogServiceTest extends TestCase
{
    public function testCatalogUsesExplicitVersionAndOnlyConfiguredSiteUrl(): void
    {
        $catalog = $this->catalog('https://mall.example.com/path/');

        $this->assertSame('customer-service.connector-catalog', $catalog['schema']);
        $this->assertSame(1, $catalog['schemaVersion']);
        $this->assertSame(CustomerServiceCatalogService::CATALOG_VERSION, $catalog['catalogVersion']);
        $this->assertMatchesRegularExpression('/^\d{4}\.\d{2}\.\d{2}\.\d+$/D', $catalog['catalogVersion']);
        $this->assertSame([
            'code' => 'mallbase',
            'name' => 'MallBase',
            'baseUrl' => 'https://mall.example.com/path',
            'healthCheckPath' => '/customer-service/api/v1/health',
            'authentication' => 'HMAC-SHA256',
            'h5Origins' => [],
        ], $catalog['platform']);

        $source = (string) file_get_contents(
            dirname(__DIR__, 5) . '/app/service/admin/client/CustomerServiceCatalogService.php'
        );
        $this->assertStringContainsString("getSystemSetting('site_url', '')", $source);
        $this->assertDoesNotMatchRegularExpression('/request\(\)|->header\(|->host\(|->domain\(/i', $source);
        $this->assertStringNotContainsString('getSystemSettingGroup', $source);
    }

    public function testCatalogRejectsMissingOrUnsafeSiteUrlWith422BusinessError(): void
    {
        foreach ([
            '',
            '   ',
            '//mall.example.com',
            'ftp://mall.example.com',
            'https://user:password@mall.example.com',
            'https://mall.example.com?source=request',
            'https://mall.example.com#fragment',
        ] as $siteUrl) {
            try {
                $this->catalog($siteUrl);
                $this->fail('Expected invalid site_url to be rejected: ' . $siteUrl);
            } catch (BusinessException $exception) {
                $this->assertSame(422, $exception->getCode());
                $this->assertStringContainsString('site_url', $exception->getMessage());
                $this->assertStringContainsString('HTTP/HTTPS', $exception->getMessage());
            }
        }
    }

    public function testResourceModelsAreCompleteAndReferencesAreClosed(): void
    {
        $catalog = $this->catalog();
        $resources = $this->indexByCode($catalog['resourceModels']);
        $tools = $this->indexByCode($catalog['connectorTools']);

        $this->assertSame(['order', 'product', 'user'], array_keys($resources));
        $this->assertSame([
            'name',
            'subtitle',
            'price',
            'market_price',
            'stock',
            'sales',
            'unit',
            'is_on_sale',
            'status',
            'image',
        ], array_column($resources['product']['fields'], 'key'));
        $this->assertSame([
            'sn',
            'status',
            'status_text',
            'total_amount',
            'freight_amount',
            'discount_amount',
            'pay_amount',
            'pay_method_text',
            'buyer_remark',
            'buyer_nickname',
            'receiver_name',
            'receiver_phone',
            'receiver_region',
            'receiver_address',
            'delivery_type',
            'delivery_type_text',
            'delivery_note',
            'logistics_company',
            'logistics_sn',
            'shipped_at',
        ], array_column($resources['order']['fields'], 'key'));
        $this->assertSame([
            'username',
            'nickname',
            'mobile',
            'email',
            'status',
            'register_type',
            'last_login_time',
            'create_time',
            'order_count',
            'paid_amount',
        ], array_column($resources['user']['fields'], 'key'));

        foreach ($resources as $resource) {
            $fieldKeys = array_column($resource['fields'], 'key');
            $this->assertNotEmpty($fieldKeys, $resource['code'] . ' fields must not be empty');
            $this->assertSame($fieldKeys, array_values(array_unique($fieldKeys)));
            $this->assertNotEmpty($resource['layout']['sections']);
            $this->assertNotEmpty($resource['layout']['canvas']['components']);
            $this->assertArrayHasKey($resource['summaryToolCode'], $tools);
            $this->assertSame($resource['code'], $tools[$resource['summaryToolCode']]['resourceDefinitionCode']);

            foreach ($resource['layout']['sections'] as $section) {
                foreach ($section['fieldKeys'] ?? [] as $key) {
                    $this->assertContains($key, $fieldKeys, $resource['code'] . ' has an unknown section field');
                }
            }
        }

        $this->assertSame(['mallbase.open_product'], array_column($resources['product']['actions'], 'code'));
        $this->assertSame(['mallbase.open_order'], array_column($resources['order']['actions'], 'code'));
        $this->assertSame([], $resources['user']['actions']);

        $resourceClientSource = (string) file_get_contents(
            dirname(__DIR__, 6) . '/frontend/uniapp/utils/customer-service-resource.js'
        );
        $this->assertStringContainsString('/pages-sub/goods/detail?id=${id}', $resourceClientSource);
        $this->assertStringContainsString('/pages-sub/order/detail?id=${id}', $resourceClientSource);
    }

    public function testToolsMatchRuntimeRoutesAndKeepSecurityBoundaries(): void
    {
        $catalog = $this->catalog();
        $tools = $this->indexByCode($catalog['connectorTools']);

        $expected = [
            'mallbase.order.add_remark' => ['POST', '/customer-service/api/v1/orders/:id/remarks'],
            'mallbase.order.search' => ['POST', '/customer-service/api/v1/orders/search'],
            'mallbase.order.ship' => ['POST', '/customer-service/api/v1/orders/:id/ship'],
            'mallbase.order.summary' => ['GET', '/customer-service/api/v1/orders/:id/summary'],
            'mallbase.product.search' => ['POST', '/customer-service/api/v1/products/search'],
            'mallbase.product.summary' => ['GET', '/customer-service/api/v1/products/:id/summary'],
            'mallbase.refund.approve' => ['POST', '/customer-service/api/v1/refunds/:id/approve'],
            'mallbase.refund.reject' => ['POST', '/customer-service/api/v1/refunds/:id/reject'],
            'mallbase.user.summary' => ['GET', '/customer-service/api/v1/users/:id/summary'],
        ];
        $this->assertSame(array_keys($expected), array_keys($tools));

        $runtimeRoutes = $this->runtimeConnectorRoutes();
        foreach ($expected as $code => [$method, $path]) {
            $this->assertSame($method, $tools[$code]['method']);
            $this->assertSame($path, $tools[$code]['endpointPath']);
            $relativePath = substr($path, strlen('/customer-service/api/v1/'));
            $this->assertSame($method, $runtimeRoutes[$relativePath] ?? null, $code . ' route mismatch');
            $this->assertNotEmpty($tools[$code]['inputSchema']);
            $this->assertNotEmpty($tools[$code]['requestMapping']);
            $this->assertNotEmpty($tools[$code]['responseMapping']);
        }

        foreach ($tools as $tool) {
            if (in_array($tool['riskLevel'], ['HIGH', 'FINANCIAL'], true)) {
                $this->assertFalse($tool['enabled'], $tool['code'] . ' must be disabled by default');
                $this->assertTrue($tool['requiresHumanApproval'], $tool['code'] . ' must require approval');
            }
            if (in_array('VISITOR', $tool['allowedActorTypes'], true)) {
                $this->assertSame('READ', $tool['riskLevel']);
                $this->assertContains($tool['operationType'], ['SEARCH', 'DETAIL']);
            }
        }

        $this->assertNotContains('VISITOR', $tools['mallbase.user.summary']['allowedActorTypes']);
        $this->assertContains('VISITOR', $tools['mallbase.order.search']['allowedActorTypes']);
        $this->assertContains('VISITOR', $tools['mallbase.order.summary']['allowedActorTypes']);
        $this->assertStringContainsString('HMAC v2', $tools['mallbase.order.search']['description']);
        $this->assertStringContainsString('HMAC v2', $tools['mallbase.order.summary']['description']);

        $serviceSource = (string) file_get_contents(
            dirname(__DIR__, 5) . '/app/service/connector/CustomerServiceConnectorService.php'
        );
        $this->assertStringContainsString('$this->requireExternalUserId($externalUserId, $authenticated)', $serviceSource);
        $this->assertStringContainsString("->where('user_id', \$userId)", $serviceSource);
    }

    public function testToolMappingsMatchUnwrappedConnectorPayloadAndRuntimeInputs(): void
    {
        $tools = $this->indexByCode($this->catalog()['connectorTools']);

        foreach (['mallbase.product.search', 'mallbase.order.search'] as $code) {
            $this->assertSame(
                ['dataPath' => '$.items', 'collectionKey' => 'items'],
                $tools[$code]['responseMapping'],
                $code . ' must map the already-unwrapped search payload'
            );
        }
        foreach (array_diff(array_keys($tools), ['mallbase.product.search', 'mallbase.order.search']) as $code) {
            $this->assertSame(
                ['dataPath' => '$'],
                $tools[$code]['responseMapping'],
                $code . ' must preserve the already-unwrapped response object'
            );
        }

        $ship = $tools['mallbase.order.ship'];
        $this->assertSame(
            ['type' => 'integer', 'title' => '物流公司 ID', 'minimum' => 1],
            $ship['inputSchema']['properties']['logisticsCompanyId']
        );
        $this->assertContains('logisticsSn', $ship['inputSchema']['allOf'][0]['then']['required']);
        $this->assertContains('deliveryNote', $ship['inputSchema']['allOf'][1]['then']['required']);
        $this->assertSame(
            ['source' => 'INPUT', 'path' => '$.logisticsCompanyId'],
            $ship['requestMapping']['body']['fields']['logistics_company_id']
        );

        $connectorSource = (string) file_get_contents(
            dirname(__DIR__, 5) . '/app/service/connector/CustomerServiceConnectorService.php'
        );
        $this->assertStringContainsString("\$payload['logistics_company_id']", $connectorSource);
        $this->assertStringContainsString("\$payload['logistics_company_code']", $connectorSource);
        $this->assertStringContainsString("\$payload['logistics_company']", $connectorSource);
        $this->assertStringContainsString("\$payload['logistics_sn']", $connectorSource);
        $this->assertStringContainsString("\$payload['delivery_note']", $connectorSource);
    }

    public function testWorkbenchModulesBindOnlyExistingResourcesAndTools(): void
    {
        $catalog = $this->catalog();
        $resources = $this->indexByCode($catalog['resourceModels']);
        $tools = $this->indexByCode($catalog['connectorTools']);
        $modules = $this->indexByCode($catalog['workbenchModules']);

        $this->assertSame(['order', 'product', 'user'], array_keys($modules));
        foreach ($modules as $module) {
            $this->assertArrayHasKey($module['resourceDefinitionCode'], $resources);
            if ($module['searchToolCode'] !== '') {
                $this->assertArrayHasKey($module['searchToolCode'], $tools);
                $this->assertSame('SEARCH', $tools[$module['searchToolCode']]['operationType']);
            }
            if ($module['detailToolCode'] !== '') {
                $this->assertArrayHasKey($module['detailToolCode'], $tools);
                $this->assertSame('DETAIL', $tools[$module['detailToolCode']]['operationType']);
            }
        }

        $this->assertFalse($modules['user']['sendable']);
        $this->assertSame([], $modules['user']['allowedMessageActorTypes']);
        $this->assertSame(['VISITOR', 'AGENT'], $modules['product']['allowedMessageActorTypes']);
        $this->assertSame(['VISITOR', 'AGENT'], $modules['order']['allowedMessageActorTypes']);
    }

    public function testSerializedCatalogContainsNoCredentialOrInternalConfigurationFields(): void
    {
        $catalog = $this->catalog();
        $json = json_encode($catalog, JSON_THROW_ON_ERROR | JSON_UNESCAPED_UNICODE | JSON_UNESCAPED_SLASHES);

        $this->assertDoesNotMatchRegularExpression(
            '/connector[_A-Z-]*secret|context[_A-Z-]*(?:secret|key|kid)|(?:access|refresh)?token|operator[_A-Z-]*admin|allowed[_A-Z-]*ips|ip[_A-Z-]*whitelist|audit[_A-Z-]*data/i',
            $json
        );
        $this->assertArrayNotHasKeyRecursive($catalog, [
            'admin_id',
            'audit',
            'connectorSigningSecret',
            'contextSecret',
            'ipAllowlist',
            'keyId',
            'kid',
            'logs',
            'operatorAdminId',
            'token',
        ]);
    }

    /**
     * Simulate the JSON response boundary so empty objects are tested as clients receive them.
     *
     * @return array<string, mixed>
     */
    private function catalog(string $siteUrl = 'https://mall.example.com'): array
    {
        $service = new CustomerServiceCatalogService(static fn(): string => $siteUrl);
        $json = json_encode($service->catalog(), JSON_THROW_ON_ERROR);

        return json_decode($json, true, 512, JSON_THROW_ON_ERROR);
    }

    /**
     * @param list<array<string, mixed>> $items
     * @return array<string, array<string, mixed>>
     */
    private function indexByCode(array $items): array
    {
        $indexed = [];
        foreach ($items as $item) {
            $indexed[$item['code']] = $item;
        }
        ksort($indexed);

        return $indexed;
    }

    /**
     * @return array<string, string>
     */
    private function runtimeConnectorRoutes(): array
    {
        $routeSource = (string) file_get_contents(dirname(__DIR__, 5) . '/route/customer_service.php');
        preg_match_all(
            "/Route::(get|post|put|delete)\\('([^']+)',\\s*'[^']+'\\)/",
            $routeSource,
            $matches,
            PREG_SET_ORDER
        );

        $routes = [];
        foreach ($matches as $match) {
            $routes[$match[2]] = strtoupper($match[1]);
        }

        return $routes;
    }

    /**
     * @param list<string> $forbiddenKeys
     */
    private function assertArrayNotHasKeyRecursive(array $value, array $forbiddenKeys): void
    {
        foreach ($value as $key => $item) {
            if (is_string($key)) {
                $this->assertNotContains($key, $forbiddenKeys, 'Forbidden catalog key: ' . $key);
            }
            if (is_array($item)) {
                $this->assertArrayNotHasKeyRecursive($item, $forbiddenKeys);
            }
        }
    }
}
