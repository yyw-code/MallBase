import { requestClient } from '#/api/request';

/** 将内置标准地区补入当前站点，返回本次新增与已存在的编码数量。 */
export function importStandardRegionsApi() {
  return requestClient.post<{ existing: number; imported: number }>(
    '/region/import',
    undefined,
    { timeout: 120_000 },
  );
}

/** 下载标准地区 SQL 文本。保留默认 JSON 解码，使权限错误走统一请求处理。 */
export function getStandardRegionsSqlApi() {
  return requestClient.get<string>('/region/export-sql', {
    responseReturn: 'body',
    timeout: 120_000,
  });
}
