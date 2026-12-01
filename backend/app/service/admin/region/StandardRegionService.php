<?php

declare(strict_types=1);

namespace app\service\admin\region;

use app\model\region\Region;
use mall_base\base\BaseService;
use mall_base\exception\BusinessException;

/**
 * 后台按编码补齐内置行政区划，保留已维护的地区及其业务引用。
 *
 * @extends BaseService<Region>
 */
class StandardRegionService extends BaseService
{
    protected string $modelClass = Region::class;

    private const BATCH_SIZE = 500;

    /**
     * 在一个事务内依层级补缺；同编码的层级或父 ID 冲突会回滚全部新增。
     *
     * @return array{imported:int,existing:int}
     */
    public function importMissing(): array
    {
        $levels = $this->readLevels();

        return $this->transaction(function () use ($levels): array {
            $imported = 0;
            $existing = 0;
            $parentIds = [];
            $newParents = [];
            foreach ($levels as $level => $records) {
                $nextParents = [];
                $newCodes = [];
                foreach (array_chunk($records, self::BATCH_SIZE) as $batch) {
                    $codes = array_column($batch, 'code');
                    $current = $this->model()->whereIn('code', $codes)->order('code')->lock(true)
                        ->column('id,code,parent_id,level', 'code');
                    $missing = [];
                    foreach ($batch as $row) {
                        $parentId = $level === 1 ? 0 : $parentIds[$row['parent_code']];
                        $stored = $current[$row['code']] ?? null;
                        if ($stored !== null) {
                            // 原有子级不能因新父级恰好拿到其悬空 ID 而被认作层级相符。
                            if (isset($newParents[$row['parent_code']]) || (int) $stored['level'] !== $level
                                || (int) $stored['parent_id'] !== $parentId) {
                                throw new BusinessException("地区编码 {$row['code']} 的父级或层级与内置数据冲突");
                            }
                            $existing++;
                            continue;
                        }

                        unset($row['parent_code']);
                        $row['parent_id'] = $parentId;
                        $row['status'] = 1;
                        $missing[] = $row;
                        if ($level < count($levels)) {
                            $newCodes[$row['code']] = true;
                        }
                    }

                    if ($missing !== []) {
                        $imported += $this->model()->insertAll($missing);
                    }
                    if ($level < count($levels)) {
                        // 子级须引用目标库真实 ID，包括原先已存在和本批新分配的 ID。
                        $nextParents += $this->model()->whereIn('code', $codes)->lock(true)->column('id', 'code');
                    }
                }
                $parentIds = $nextParents;
                $newParents = $newCodes;
            }

            return compact('imported', 'existing');
        });
    }

    /** 按当前站点表前缀生成可在目标库重复执行的补缺 SQL 文件。 */
    public function exportSql(): string
    {
        $table = $this->model()->db()->getTable();
        return (new StandardRegionSql())->generate($table, $this->readLevels(), self::BATCH_SIZE);
    }

    /** 读取本版本随包发布的行政区划，校验完整结构并记录四级路径及同级顺序。 */
    protected function readLevels(): array
    {
        $file = root_path() . 'install/data/region/pcas-code.json';
        $data = file_get_contents($file);
        if ($data === false) {
            throw new \RuntimeException('无法读取内置地区数据');
        }
        $tree = json_decode($data, true, 32, JSON_THROW_ON_ERROR);
        if (!is_array($tree) || !$tree || !array_is_list($tree)) {
            throw new \UnexpectedValueException('内置地区数据格式错误');
        }
        $levels = [];
        $codes = [];
        $this->collectRows($tree, [], $levels, $codes);
        return $levels;
    }

    /** 将同级节点整理为可批量入库的行，拒绝重复编码或超出四级的数据。 */
    private function collectRows(array $nodes, array $parents, array &$levels, array &$codes): void
    {
        $level = count($parents) + 1;
        foreach ($nodes as $sort => $node) {
            $code = $node['code'] ?? '';
            $name = $node['name'] ?? '';
            $children = $node['children'] ?? [];
            if (!is_string($code) || !preg_match('/^\d{1,20}$/D', $code) || isset($codes[$code])
                || !is_string($name) || trim($name) === '' || mb_strlen($name) > 100
                || $level > 4 || !is_array($children) || !array_is_list($children)) {
                throw new \UnexpectedValueException('内置地区数据的编码、名称或层级无效');
            }
            $codes[$code] = true;
            $path = [...$parents, $code];
            $levels[$level][] = [
                'code' => $code,
                'name' => $name,
                'level' => $level,
                'parent_code' => $parents === [] ? null : $parents[array_key_last($parents)],
                'path_codes' => implode(',', $path),
                'sort' => $sort,
            ];
            if ($children !== []) {
                $this->collectRows($children, $path, $levels, $codes);
            }
        }
    }
}
