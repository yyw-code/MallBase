<?php

declare(strict_types=1);

namespace Tests\Feature\Region;

use app\middleware\admin\CheckPermission;
use app\middleware\admin\JwtAuth;
use app\model\auth\Permission;
use app\service\admin\region\RegionService;
use app\service\admin\region\StandardRegionService;
use mall_base\exception\BusinessException;
use PHPUnit\Framework\Attributes\PreserveGlobalState;
use PHPUnit\Framework\Attributes\RunTestsInSeparateProcesses;
use PHPUnit\Framework\TestCase;
use think\App;
use think\facade\Db;

#[RunTestsInSeparateProcesses]
#[PreserveGlobalState(false)]
final class StandardRegionImportTest extends TestCase
{
    /** 配置只在本进程存在的地区测试库，隔离项目默认数据库和缓存。 */
    protected function setUp(): void
    {
        $root = dirname(__DIR__, 3);
        require_once $root . '/vendor/topthink/framework/src/helper.php';
        $app = new App($root);
        $app->initialize();
        $app->config->set([
            'default' => 'region_fixture',
            'cache_store' => 'file',
            'connections' => ['region_fixture' => ['type' => 'sqlite', 'database' => ':memory:', 'prefix' => 'fixture_']],
        ], 'database');
        Db::execute('CREATE TABLE fixture_region (id INTEGER PRIMARY KEY AUTOINCREMENT, code TEXT NOT NULL UNIQUE,
            name TEXT NOT NULL, parent_id INTEGER NOT NULL, level INTEGER NOT NULL, status INTEGER NOT NULL,
            sort INTEGER NOT NULL, path_codes TEXT NOT NULL)');
    }

    /** 保留维护值和真实 ID，同时补齐跨批次的子级；再次导入只统计已有编码。 */
    public function testImportsMissingHierarchyAndPreservesExistingRowsOnReplay(): void
    {
        Db::execute("INSERT INTO fixture_region VALUES (12345,'11','本地省名',0,1,0,58,'11')");
        $service = new StandardRegionService();
        $count = substr_count(file_get_contents(root_path() . 'install/data/region/pcas-code.json'), '"code"');
        self::assertSame(['imported' => $count - 1, 'existing' => 1], $service->importMissing());
        $province = Db::name('region')->where('code', '11')->find();
        self::assertSame('本地省名', $province['name']);
        self::assertSame(0, (int) $province['status']);
        self::assertSame(58, (int) $province['sort']);
        self::assertSame(12345, (int) Db::name('region')->where('code', '1101')->value('parent_id'));
        $street = Db::name('region')->where('code', '110101002')->find();
        self::assertSame(1, (int) $street['sort']);
        self::assertSame('11,1101,110101,110101002', $street['path_codes']);
        self::assertSame((int) Db::name('region')->where('code', '110101')->value('id'), (int) $street['parent_id']);
        self::assertSame(['imported' => 0, 'existing' => $count], $service->importMissing());
        self::assertSame($province, Db::name('region')->where('code', '11')->find());
    }

    /** 分别验证父级冲突和层级冲突，较早批次插入的地区也须回滚。 */
    public function testParentAndLevelConflictsRollBackEarlierLevels(): void
    {
        $service = new StandardRegionService();
        // 第一个夹具的父 ID 正好等于下一次自增值；悬空引用仍然属于冲突。
        foreach ([[2, 2], [2, 999], [3, 1]] as [$level, $parent]) {
            Db::name('region')->insert(['code' => '1101', 'name' => '本地市', 'parent_id' => $parent,
                'level' => $level, 'sort' => 0, 'status' => 1, 'path_codes' => '1101']);
            try {
                $service->importMissing();
                self::fail('冲突的地区不可导入');
            } catch (BusinessException $exception) {
                self::assertStringContainsString('1101', $exception->getMessage());
            }
            self::assertSame(1, Db::name('region')->count());
            Db::name('region')->where('code', '1101')->delete();
        }
    }

    /** 删除应读取事务开始时已提交的整个子树，并同步失效该子树的业务引用。 */
    public function testRegionDeletionIncludesDescendantsPresentWhenItsTransactionStarts(): void
    {
        Db::execute("INSERT INTO fixture_region VALUES (1,'11','北京市',0,1,1,0,'11'),
            (2,'1101','市辖区',1,2,1,0,'11,1101'), (9,'12','天津市',0,1,1,1,'12')");
        Db::execute('CREATE TABLE fixture_user_address (id INTEGER PRIMARY KEY, province_id INTEGER NOT NULL,
            city_id INTEGER NOT NULL, district_id INTEGER NOT NULL, street_id INTEGER NOT NULL, delete_time TEXT,
            region_status INTEGER NOT NULL, region_invalid_reason TEXT)');
        Db::execute('CREATE TABLE fixture_freight_template_rule (id INTEGER PRIMARY KEY, region_ids JSON NOT NULL,
            region_status INTEGER NOT NULL, region_invalid_reason TEXT)');

        $service = new class extends RegionService {
            /** 模拟另一个导入事务在删除开始读取子树前提交新增记录。 */
            protected function transaction(callable $callback)
            {
                Db::execute("INSERT INTO fixture_region VALUES (3,'110101','东城区',2,3,1,0,'11,1101,110101'),
                    (4,'110101002','景山街道',3,4,1,1,'11,1101,110101,110101002')");
                Db::execute('INSERT INTO fixture_user_address VALUES (1,1,2,3,4,NULL,1,NULL), (2,9,0,0,0,NULL,1,NULL)');
                Db::execute("INSERT INTO fixture_freight_template_rule VALUES (1,'[4]',1,NULL), (2,'[9]',1,NULL)");

                return parent::transaction($callback);
            }
        };

        self::assertTrue($service->delete(2));
        self::assertSame([1, 9], Db::name('region')->order('id')->column('id'));

        $reason = '关联地区已删除，请执行更新失效数据';
        foreach (['user_address', 'freight_template_rule'] as $table) {
            $rows = Db::name($table)->order('id')->column('region_status,region_invalid_reason', 'id');
            self::assertSame(0, (int) $rows[1]['region_status'], $table);
            self::assertSame($reason, $rows[1]['region_invalid_reason']);
            self::assertSame(1, (int) $rows[2]['region_status']);
            self::assertNull($rows[2]['region_invalid_reason']);
        }
    }

    /** SQL 包含全部标准记录，并使用测试连接的实际表前缀。 */
    public function testSqlExportsTheBuiltInDatasetWithConfiguredPrefix(): void
    {
        $sql = (new StandardRegionService())->exportSql();
        self::assertStringContainsString('INSERT INTO `fixture_region`', $sql);
        self::assertStringContainsString("('110101002','景山街道',4,'110101','11,1101,110101,110101002',1)", $sql);
        $count = substr_count(file_get_contents(root_path() . 'install/data/region/pcas-code.json'), '"code"');
        self::assertSame($count, preg_match_all("/^\\('\\d+',/m", $sql));
    }

    /** 验证两个入口注册到后台鉴权组，各自使用可独立分配的按钮权限。 */
    public function testAdminImportAndExportRegisterSeparateButtonPermissions(): void
    {
        $router = app()->route;
        $router->lazy(false);
        require root_path() . 'route/admin.php';
        $routes = array_column($router->getRuleList(), null, 'name');
        foreach (['SystemRegionImport' => ['post', 'import'], 'SystemRegionExportSql' => ['get', 'export-sql']] as $name => [$method, $path]) {
            $route = $routes[$name];
            self::assertSame($method, $route['method']);
            self::assertSame('admin/api/region/' . $path, $route['rule']);
            self::assertTrue($route['option']['_auth']);
            self::assertSame(Permission::TYPE_BUTTON, $route['option']['_type']);
            self::assertContains(JwtAuth::class, $route['option']['middleware']);
            self::assertContains(CheckPermission::class, $route['option']['middleware']);
        }
    }
}
