import { expect, test } from '@playwright/test';

import { authLogin } from './common/auth';

test('the backend menu and API no longer expose online upgrades', async ({
  page,
}) => {
  await page.goto('/auth/login?e2e=1');
  const { accessToken } = await authLogin(page);
  expect(accessToken).toBeTruthy();

  const headers = { Authorization: `Bearer ${accessToken}` };
  const menuResponse = await page.request.get('/admin/api/auth/permission/menu', {
    headers,
  });
  expect(menuResponse.ok()).toBeTruthy();
  const menu = await menuResponse.json();
  expect(menu.code).toBe(200);
  expect(menu.data.routes.length).toBeGreaterThan(0);
  expect(JSON.stringify(menu.data.routes)).not.toContain('/system/upgrade');

  const oldOverview = await page.request.get('/admin/api/system/upgrade/overview', {
    headers,
  });
  expect(await oldOverview.json()).toMatchObject({ code: 404 });
});
