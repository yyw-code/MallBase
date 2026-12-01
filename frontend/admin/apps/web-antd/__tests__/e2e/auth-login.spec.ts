import { expect, test } from '@playwright/test';

import { authLogin } from './common/auth';

test.beforeEach(async ({ page }) => {
  await page.goto('/auth/login?e2e=1');
});

test.describe('WebAntd Auth Login', () => {
  test('only offers the administrator password sign-in', async ({ page }) => {
    await expect(page.getByRole('button', { name: 'login' })).toBeVisible();
    await expect(page.locator('input[name="username"]')).toBeVisible();
    await expect(page.locator('input[name="password"]')).toBeVisible();
    await expect(
      page.getByText(
        /忘记密码|手机号登录|扫码登录|创建账号|Forget Password|Mobile Login|QR Code Login|Create Account/i,
      ),
    ).toHaveCount(0);
  });

  for (const path of [
    '/auth/code-login',
    '/auth/qrcode-login',
    '/auth/register',
    '/auth/forget-password',
  ]) {
    test(`requires sign-in when opening the retired page ${path}`, async ({
      page,
    }) => {
      await page.goto(path);
      await expect(page).toHaveURL((url) => url.pathname === '/auth/login');
      await expect(page.locator('input[name="username"]')).toBeVisible();
    });
  }

  test('should login with backend credentials', async ({ page }) => {
    await authLogin(page);
    await expect(page).not.toHaveURL(/\/auth\/login/);
  });

  test('should ignore login page redirect after login', async ({ page }) => {
    await page.goto(
      `/auth/login?e2e=1&redirect=${encodeURIComponent('/auth/login?e2e=1')}`,
    );

    await authLogin(page);

    await expect(page).not.toHaveURL(/\/auth\/login/);
  });
});
