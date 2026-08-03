<?php

declare(strict_types=1);

namespace Tests\Unit\Route;

use PHPUnit\Framework\TestCase;

final class CustomerServiceCatalogRouteContractTest extends TestCase
{
    public function testCatalogIsAnAuthenticatedAdminRouteUsingClientConfigPermission(): void
    {
        $root = dirname(__DIR__, 3);
        $adminRoute = (string) file_get_contents($root . '/route/api/admin/client.php');
        $connectorRoute = (string) file_get_contents($root . '/route/customer_service.php');

        $start = strpos($adminRoute, "Route::group('client/config/customer-service'");
        $end = strpos($adminRoute, "Route::group('client/page'", (int) $start);
        $this->assertIsInt($start);
        $this->assertIsInt($end);
        $catalogRoute = substr($adminRoute, $start, $end - $start);

        $this->assertStringContainsString("Route::get('catalog', 'catalog')", $catalogRoute);
        $this->assertStringContainsString("name('SystemClientCustomerServiceCatalog')", $catalogRoute);
        $this->assertStringContainsString("'_auth' => true", $catalogRoute);
        $this->assertStringContainsString("'_permission' => 'SystemClientConfig'", $catalogRoute);
        $this->assertStringContainsString('JwtAuth::class', $catalogRoute);
        $this->assertStringContainsString('CheckPermission::class', $catalogRoute);
        $this->assertStringNotContainsString("'_alias'", $catalogRoute);
        $this->assertStringNotContainsString("'_group_code'", $catalogRoute);
        $this->assertStringNotContainsString('CustomerServiceCatalogController', $connectorRoute);
        $this->assertStringNotContainsString('client/config/customer-service', $connectorRoute);
    }
}
