<?php
declare(strict_types=1);

namespace app\controller\admin\region;

use app\service\admin\region\RegionService;
use app\service\admin\region\StandardRegionService;
use app\service\RegionResolverService;
use app\validate\admin\region\RegionValidate;
use mall_base\base\BaseController;

/**
 * @extends BaseController<RegionService>
 */
class RegionController extends BaseController
{
    protected string $serviceClass = RegionService::class;

    /** 补齐内置行政区划，并返回新增与已有的编码数。 */
    public function import()
    {
        return $this->success($this->service(StandardRegionService::class)->importMissing(), '地区导入完成');
    }

    /** 下载在指定目标库执行的标准地区补缺 SQL 附件。 */
    public function exportSql()
    {
        return response($this->service(StandardRegionService::class)->exportSql(), 200, [
            'Content-Type' => 'application/sql; charset=utf-8',
            'Content-Disposition' => 'attachment; filename="mallbase-regions.sql"',
        ]);
    }

    public function list()
    {
        $where = $this->request->param(['keyword', 'level', 'status', 'parent_id']);
        [$page, $limit] = $this->getPagination(1, 20);
        return $this->success($this->service()->getList($where, $page, $limit), '获取成功');
    }

    public function children()
    {
        $parentId = (int) $this->request->param('parent_id', 0);
        return $this->success(app()->make(RegionResolverService::class)->getChildren($parentId), '获取成功');
    }

    public function path($id)
    {
        return $this->success(app()->make(RegionResolverService::class)->getPath((int) $id), '获取成功');
    }

    public function info($id)
    {
        return $this->success($this->service()->getInfo((int) $id), '获取成功');
    }

    public function create()
    {
        $data = $this->request->param(['parent_id', 'code', 'name', 'level', 'status', 'sort']);
        $this->validate($data, RegionValidate::class . '.create');
        return $this->success(['id' => $this->service()->create($data)], '创建成功');
    }

    public function update($id)
    {
        $data = $this->request->param(['parent_id', 'code', 'name', 'level', 'status', 'sort']);
        $this->validate($data, RegionValidate::class . '.update');
        $this->service()->update((int) $id, $data);
        return $this->success(null, '更新成功');
    }

    public function updateStatus($id)
    {
        $data = $this->request->param(['status']);
        $this->validate($data, RegionValidate::class . '.status');
        $this->service()->updateStatus((int) $id, (int) $data['status']);
        return $this->success(null, '更新成功');
    }

    public function delete($id)
    {
        $this->service()->delete((int) $id);
        return $this->success(null, '删除成功');
    }
}
