import { readFile } from 'node:fs/promises';
import { env } from 'node:process';

import { expect, test } from '@playwright/test';

import { authLogin } from './common/auth';

test.beforeEach(async ({ page }) => {
  await page.goto('/auth/login?e2e=1');
  await authLogin(page);
  await expect(page).not.toHaveURL(/\/auth\/login/);
  const [initialList] = await Promise.all([
    page.waitForResponse((result) =>
      new URL(result.url()).pathname.endsWith('/region/list'),
    ),
    page.goto('/region'),
  ]);
  const initial = await initialList.json();
  expect(initial.code).toBe(200);
  await expect(page.getByRole('heading', { name: '地区管理' })).toBeVisible();
});

test('列表无结果时可取消导入并下载完整的标准地区 SQL', async ({ page }) => {
  await page.getByPlaceholder('名称/编码').fill('e2e-no-such-region');
  const listResult = page.waitForResponse(
    (response) =>
      response.url().includes('/region/list') &&
      new URL(response.url()).searchParams.get('keyword') ===
        'e2e-no-such-region',
  );
  await page.getByRole('button', { name: /搜\s*索/ }).click();
  const filteredResponse = await listResult;
  expect(await filteredResponse.json()).toMatchObject({
    code: 200,
    data: { list: [], total: 0 },
  });

  const imports: string[] = [];
  page.on('request', (request) => {
    if (new URL(request.url()).pathname.endsWith('/region/import')) {
      imports.push(request.method());
    }
  });
  await page.getByRole('button', { name: '在线导入标准地区' }).click();
  const dialog = page.getByRole('dialog');
  await expect(
    dialog.getByText('已存在的编码', { exact: false }),
  ).toBeVisible();
  await dialog.getByRole('button', { name: /取\s*消/ }).click();
  await expect(dialog).toBeHidden();

  const [response, download] = await Promise.all([
    page.waitForResponse((result) =>
      new URL(result.url()).pathname.endsWith('/region/export-sql'),
    ),
    page.waitForEvent('download'),
    page.getByRole('button', { name: '下载标准地区 SQL' }).click(),
  ]);
  expect(response.request().method()).toBe('GET');
  expect(response.ok()).toBe(true);
  expect(response.headers()['content-disposition']).toContain('attachment');
  expect(download.suggestedFilename()).toBe('mallbase-regions.sql');
  const file = await download.path();
  if (!file) throw new Error('未收到标准地区 SQL 下载文件');
  const contents = await readFile(file, 'utf8');
  expect(contents).toBe(await response.text());
  expect(contents).toMatch(/\bINSERT\b/i);
  expect(imports).toEqual([]);
});

test('隔离地区库确认导入后显示新增和跳过数量，并刷新地区列表', async ({
  page,
}) => {
  test.skip(
    env.E2E_REGION_IMPORT !== '1',
    '此用例写入整套标准地区，需要指向专用测试库并设置 E2E_REGION_IMPORT=1',
  );
  test.setTimeout(150_000);
  await page.getByRole('button', { name: '在线导入标准地区' }).click();
  const [response, refreshed] = await Promise.all([
    page.waitForResponse(
      (result) =>
        result.request().method() === 'POST' &&
        new URL(result.url()).pathname.endsWith('/region/import'),
      { timeout: 120_000 },
    ),
    page.waitForResponse(
      (result) => new URL(result.url()).pathname.endsWith('/region/list'),
      { timeout: 120_000 },
    ),
    page.getByRole('dialog').getByRole('button', { name: '确认导入' }).click(),
  ]);
  const { code, data } = await response.json();
  expect(code).toBe(200);
  expect(data.imported).toBeGreaterThanOrEqual(0);
  expect(data.existing).toBeGreaterThanOrEqual(0);
  expect(data.imported + data.existing).toBeGreaterThan(0);
  const list = await refreshed.json();
  expect(list.code).toBe(200);
  expect(list.data.total).toBeGreaterThan(0);
  await expect(
    page.getByText(
      `已新增 ${data.imported} 个地区，跳过 ${data.existing} 个已有编码`,
    ),
  ).toBeVisible();
});
