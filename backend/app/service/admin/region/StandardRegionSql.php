<?php

declare(strict_types=1);

namespace app\service\admin\region;

/** 将标准地区生成独立的 MySQL 补缺脚本，由目标库分配真实地区 ID。 */
final class StandardRegionSql
{
    /** 导出可重复执行的 SQL，冲突时回滚并在最后的结果集中报告地区编码。 */
    public function generate(string $table, array $levels, int $batchSize): string
    {
        $table = '`' . str_replace('`', '``', $table) . '`';
        $total = array_sum(array_map('count', $levels));
        $sql = <<<SQL
-- MallBase 内置行政区划补缺。选择与本文件表前缀相符的目标数据库。
-- 使用新的 MySQL 连接完整执行，遇到 SQL 错误时停止并断开连接。
-- 账号需要查询和锁定地区记录、新增地区以及创建临时表的权限。最后的结果行显示是否已提交。
SET NAMES utf8mb4;
DROP TEMPORARY TABLE IF EXISTS mallbase_standard_region_source;
CREATE TEMPORARY TABLE mallbase_standard_region_source (
    PRIMARY KEY (code), KEY region_source_level (level)
) ENGINE=InnoDB AS
SELECT code, name, level, code AS parent_code, path_codes, sort FROM {$table} WHERE 1=0;

SQL;
        foreach ($levels as $rows) {
            foreach (array_chunk($rows, $batchSize) as $batch) {
                $values = [];
                foreach ($batch as $row) {
                    // 只有名称是自由文本。反斜线和控制字符用十六进制表示，兼容各种 sql_mode。
                    $name = $row['name'];
                    $name = preg_match('/[\\\\[:cntrl:]]/', $name)
                        ? '0x' . bin2hex($name)
                        : "'" . str_replace("'", "''", $name) . "'";
                    $values[] = sprintf("('%s',%s,%d,'%s','%s',%d)",
                        $row['code'], $name, $row['level'], $row['parent_code'] ?? '', $row['path_codes'], $row['sort']);
                }
                $sql .= "INSERT INTO mallbase_standard_region_source (code,name,level,parent_code,path_codes,sort) VALUES\n"
                    . implode(",\n", $values) . ";\n";
            }
        }

        $sql .= <<<SQL

SET TRANSACTION ISOLATION LEVEL REPEATABLE READ;
START TRANSACTION;
-- 锁定本次合并依据的现有地区及主键间隙，直至作出最终提交或回滚决定。
SELECT COUNT(*) INTO @mb_region_locked FROM {$table} FORCE INDEX (PRIMARY) FOR UPDATE;
SELECT COUNT(*) INTO @mb_region_total FROM mallbase_standard_region_source;
SELECT COUNT(*), MIN(CASE WHEN r.level <> s.level
       OR (s.level = 1 AND r.parent_id <> 0)
       OR (s.level > 1 AND NOT (p.code <=> s.parent_code)) THEN s.code END)
INTO @mb_region_existing, @mb_region_conflict
FROM mallbase_standard_region_source s
JOIN {$table} r ON r.code = s.code
LEFT JOIN {$table} p ON p.id = r.parent_id;

SQL;
        foreach (array_keys($levels) as $level) {
            $sql .= <<<SQL
INSERT INTO {$table} (parent_id,code,name,level,path_codes,status,sort)
SELECT COALESCE(p.id,0),s.code,s.name,s.level,s.path_codes,1,s.sort
FROM mallbase_standard_region_source s
LEFT JOIN {$table} p ON s.level > 1 AND p.code = s.parent_code
LEFT JOIN {$table} r ON r.code = s.code
WHERE s.level = {$level} AND r.id IS NULL AND (s.level = 1 OR p.id IS NOT NULL)
  AND @mb_region_conflict IS NULL AND @mb_region_total = {$total}
ORDER BY s.parent_code,s.sort,s.code;

SQL;
        }
        return $sql . <<<SQL
SELECT MIN(s.code) INTO @mb_region_missing
FROM mallbase_standard_region_source s LEFT JOIN {$table} r ON r.code = s.code WHERE r.id IS NULL;
SET @mb_region_ok = @mb_region_total = {$total} AND @mb_region_conflict IS NULL AND @mb_region_missing IS NULL;
SET @mb_region_action = IF(@mb_region_ok, 'COMMIT', 'ROLLBACK');
PREPARE mallbase_finish_region_import FROM @mb_region_action;
EXECUTE mallbase_finish_region_import;
DEALLOCATE PREPARE mallbase_finish_region_import;
DROP TEMPORARY TABLE mallbase_standard_region_source;
SELECT CASE WHEN @mb_region_total <> {$total} THEN '回滚：内置地区数据不完整'
            WHEN @mb_region_conflict IS NOT NULL THEN '回滚：地区父级或层级冲突'
            WHEN @mb_region_missing IS NOT NULL THEN '回滚：地区数据不完整'
            ELSE '导入成功' END AS result,
       COALESCE(@mb_region_conflict, @mb_region_missing) AS region_code,
       IF(@mb_region_ok, @mb_region_total - @mb_region_existing, 0) AS imported,
       @mb_region_existing AS existing;

SQL;
    }
}
