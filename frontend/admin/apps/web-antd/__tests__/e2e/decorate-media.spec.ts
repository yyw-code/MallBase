import type { Locator } from '@playwright/test';

import { Buffer } from 'node:buffer';
import { randomUUID } from 'node:crypto';
import { env } from 'node:process';

import { expect, test } from '@playwright/test';

import { authLogin } from './common/auth';

/** 检查浏览器实际解码了图片，避免把返回 HTML 的 200 响应当作正常素材。 */
async function expectDecodedImage(image: Locator) {
  await expect(image).toBeVisible();
  await expect
    .poll(() =>
      image.evaluate((element) => (element as HTMLImageElement).naturalWidth),
    )
    .toBeGreaterThan(0);
}

/** 提取接口已给出的可渲染地址，素材 ID 由接口回填的完整地址承载。 */
function getConfigIcon(value?: string | { full_url?: string; url?: string }) {
  const address =
    typeof value === 'string' ? value : value?.full_url || value?.url;
  return address?.match(
    /(?:^|\/)([^/?#]+\.(?:avif|gif|jpe?g|png|svg|webp))(?:[?#]|$)/i,
  )?.[1];
}

test('主题预览显示当前底栏和可解码的默认装修素材', async ({ page }) => {
  await page.goto('/auth/login?e2e=1');
  await authLogin(page);
  await expect(page).not.toHaveURL(/\/auth\/login/);

  const [response] = await Promise.all([
    page.waitForResponse((result) => {
      return (
        result.request().method() === 'GET' &&
        new URL(result.url()).pathname === '/client/api/decorate/config'
      );
    }),
    page.goto('/client/theme'),
  ]);
  expect(response.ok()).toBe(true);
  const { code, data } = await response.json();
  expect(code).toBe(200);
  const items: Array<{
    activeIcon?: Parameters<typeof getConfigIcon>[0];
    enabled?: boolean;
    icon?: Parameters<typeof getConfigIcon>[0];
    label?: string;
    path?: string;
    selected_icon?: Parameters<typeof getConfigIcon>[0];
    text?: string;
    title?: string;
    visible?: boolean;
  }> = data.tabbar.schema.items;
  const visibleItems = items.filter(
    (item) => item.enabled !== false && item.visible !== false,
  );
  const labels = visibleItems.map(
    (item) => item.text || item.label || item.title || '',
  );
  expect(labels.length).toBeGreaterThanOrEqual(2);

  const setting = page.locator('.setting-preview');
  const tabbar = setting.locator('.client-phone-preview__tabbar-item');
  await expect(tabbar.locator('small')).toHaveText(labels);
  for (const [index, item] of visibleItems.entries()) {
    const image = tabbar.nth(index).locator('.tabbar-icon img');
    await expectDecodedImage(image);
    const isProfile = item.path === '/pages/profile/index';
    const icon = getConfigIcon(item.icon);
    const selectedIcon = getConfigIcon(item.selected_icon || item.activeIcon);
    const expected = isProfile
      ? selectedIcon || icon || 'profile-active.png'
      : icon;
    if (expected) {
      expect(
        new URL((await image.getAttribute('src')) || '', page.url()).pathname,
      ).toContain(`/${expected}`);
    }
  }
  await expectDecodedImage(
    setting.locator('.profile-entry-icon--order img').first(),
  );

  await page.getByRole('tab', { name: '主题列表' }).click();
  await page.getByRole('button', { name: '新增主题' }).click();
  const editorPreview = page.locator('.theme-modal-preview');
  await expectDecodedImage(
    editorPreview.locator('.home-nav__icon img').first(),
  );

  await test.step('装修配置不可用时预览底栏仍有默认图片', async () => {
    await page.route('**/client/api/decorate/config', (route) => route.abort());
    await page.reload();
    const defaultActiveIcon = setting.locator(
      '.client-phone-preview__tabbar-item.active .tabbar-icon img',
    );
    await expect(defaultActiveIcon).toHaveAttribute(
      'src',
      /profile-active\.png(?:\?|$)/,
    );
    await expectDecodedImage(defaultActiveIcon);
  });
});

test('装修轮播图支持上传、换图、清除和保存后回显', async ({ page }) => {
  test.skip(
    env.E2E_DECORATE_MEDIA !== '1',
    '此用例创建装修草稿并上传文件，需要专用测试库和存储，并设置 E2E_DECORATE_MEDIA=1',
  );
  test.setTimeout(90_000);
  await page.setViewportSize({ height: 900, width: 1600 });
  await page.goto('/auth/login?e2e=1');
  const { accessToken } = await authLogin(page);
  await expect(page).not.toHaveURL(/\/auth\/login/);
  expect(accessToken).toBeTruthy();

  const schemeName = `E2E装修素材-${randomUUID().slice(0, 8)}`;
  const assetName = `${schemeName}.png`;
  const editor = page.locator('.decorate-editor');
  const toolbar = editor.locator(
    '.preview-canvas-panel .decorate-home-actions',
  );
  const imageField = editor.locator('.banner-item-row__image').first();
  const picker = page.getByRole('dialog', { name: '选择素材' });
  let assetId: number | undefined;
  let schemeId: number | undefined;

  try {
    await page.goto('/client/decorate/home');
    await page
      .locator('.decorate-card-title')
      .getByRole('button', { name: '新建方案' })
      .click();
    await toolbar.getByRole('button', { name: /^更\s*多$/ }).click();
    await page.getByRole('menuitem', { name: '方案设置' }).click();
    await page.getByPlaceholder('请输入方案名称').fill(schemeName);
    await page.keyboard.press('Escape');
    await editor
      .locator('.component-library')
      .getByRole('button', { name: '轮播图' })
      .click();

    await imageField.locator('.anticon-delete').click();
    await imageField.locator('.asset-picker-trigger').click();
    const png = await page.evaluate(() => {
      const canvas = document.createElement('canvas');
      canvas.width = 32;
      canvas.height = 32;
      const context = canvas.getContext('2d');
      if (!context) throw new Error('无法创建测试图片');
      const pixels = context.createImageData(canvas.width, canvas.height);
      crypto.getRandomValues(pixels.data);
      context.putImageData(pixels, 0, 0);
      return canvas.toDataURL('image/png').split(',')[1];
    });
    if (!png) throw new Error('未生成测试图片');
    const [uploadResponse] = await Promise.all([
      page.waitForResponse((result) =>
        new URL(result.url()).pathname.endsWith('/upload/single'),
      ),
      picker.locator('input[type=file]').setInputFiles({
        buffer: Buffer.from(png, 'base64'),
        mimeType: 'image/png',
        name: assetName,
      }),
    ]);
    expect(uploadResponse.ok()).toBe(true);
    const uploaded = await uploadResponse.json();
    expect(uploaded.code).toBe(200);
    assetId = uploaded.data.asset_id;
    expect(assetId).toBeGreaterThan(0);
    await expect(
      picker
        .locator('.asset-picker__card--active')
        .getByText(assetName, { exact: true }),
    ).toBeVisible();
    await picker.getByRole('button', { name: /确\s*定/ }).click();
    const thumbnail = imageField.locator('.ant-upload-list-item-thumbnail img');
    await expectDecodedImage(thumbnail);

    const save = toolbar.getByRole('button', { name: /^保\s*存$/ });
    const [created] = await Promise.all([
      page.waitForResponse((result) =>
        new URL(result.url()).pathname.endsWith(
          '/client/decorate/scheme/create',
        ),
      ),
      save.click(),
    ]);
    expect(created.ok()).toBe(true);
    const saved = await created.json();
    expect(saved.code).toBe(200);
    schemeId = saved.data.id;
    expect(schemeId).toBeGreaterThan(0);
    expect(created.request().postDataJSON().schema.modules).toEqual([
      expect.objectContaining({
        props: expect.objectContaining({
          items: expect.arrayContaining([
            expect.objectContaining({ image: assetId }),
          ]),
        }),
        type: 'banner',
      }),
    ]);

    await toolbar.getByRole('button', { name: '返回列表' }).click();
    const card = page
      .locator('.decorate-overview-card')
      .filter({ hasText: schemeName });
    await card.getByRole('button', { name: '编辑' }).click();
    await expectDecodedImage(thumbnail);
    const uploadedUrl = await thumbnail.getAttribute('src');
    expect(uploadedUrl).toContain(
      new URL(uploaded.data.full_url, page.url()).pathname,
    );

    await imageField.locator('.anticon-delete').click();
    await expect(thumbnail).toHaveCount(0);
    await imageField.locator('.asset-picker-trigger').click();
    const selection = picker
      .locator('.asset-picker__card')
      .filter({ hasNotText: assetName })
      .first();
    const selectedUrl = await selection.locator('img').getAttribute('src');
    if (!selectedUrl) throw new Error('素材库中缺少可回显的替换图片');
    await selection.click();
    await picker.getByRole('button', { name: /确\s*定/ }).click();
    await expect(thumbnail).toHaveAttribute('src', selectedUrl);
    await expectDecodedImage(thumbnail);
  } finally {
    const headers = { Authorization: `Bearer ${accessToken}` };
    if (schemeId) {
      const response = await page.request.delete(
        `/admin/api/client/decorate/scheme/delete/${schemeId}`,
        { headers },
      );
      expect(await response.json()).toMatchObject({ code: 200 });
    }
    if (assetId) {
      const response = await page.request.delete(
        `/admin/api/upload/asset/delete/${assetId}`,
        { headers },
      );
      expect(await response.json()).toMatchObject({ code: 200 });
    }
  }
});
