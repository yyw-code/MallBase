import { expect, test } from '@playwright/test';

import { authLogin } from './common/auth';

test('首页装修在不同窗口尺寸下保留编辑区域与方案操作', async ({ page }) => {
  await page.setViewportSize({ height: 855, width: 1920 });
  await page.goto('/auth/login?e2e=1');
  await authLogin(page);
  await expect(page).not.toHaveURL(/\/auth\/login/);

  await page.goto('/client/decorate/home');
  // 使用未保存的方案草稿，测试不依赖预先创建的自定义方案。
  await page
    .locator('.decorate-card-title')
    .getByRole('button', { name: '新建方案' })
    .click();

  const editor = page.locator('.decorate-editor');
  const library = editor.locator('.component-library');
  const canvas = editor.locator('.phone-canvas');
  const propertyPanel = editor.locator('.property-panel');
  const toolbar = editor.locator(
    '.preview-canvas-panel .decorate-scheme-actions',
  );
  const returnToList = toolbar.getByRole('button', { name: '返回列表' });
  const selectScheme = toolbar.getByRole('combobox', { name: '切换方案' });
  const more = toolbar.getByRole('button', { name: /^更\s*多$/ });
  const save = toolbar.getByRole('button', { name: /^保\s*存$/ });
  const search = library.getByRole('button', { name: '搜索框' });
  const settings = page.getByRole('menuitem', { name: '方案设置' });
  const copy = page.getByRole('menuitem', { name: '复制' });
  const remove = page.getByRole('menuitem', { name: '删除' });

  await expect(
    page.locator('.decorate-page--editor .decorate-top'),
  ).toHaveCount(0);
  await expect(toolbar.locator('.ant-select-loading')).toHaveCount(0);
  await expect(save).toBeEnabled();
  await search.click();
  const moduleSettings = propertyPanel.getByText('模块设置', { exact: true });
  await expect(moduleSettings).toBeVisible();

  for (const viewport of [
    { height: 855, width: 1920 },
    { height: 768, width: 1366 },
    { height: 720, width: 1280 },
  ]) {
    await test.step(`${viewport.width} × ${viewport.height} 显示完整三栏`, async () => {
      await page.setViewportSize(viewport);
      await expect(save).toBeInViewport({ ratio: 0.99 });
      await expect(canvas).toBeInViewport();
      await expect(async () => {
        const [backBounds, selectBounds, moreBounds, saveBounds] =
          await Promise.all([
            returnToList.boundingBox(),
            selectScheme.boundingBox(),
            more.boundingBox(),
            save.boundingBox(),
          ]);
        const controls = [backBounds, selectBounds, moreBounds, saveBounds];
        expect(controls.every(Boolean)).toBe(true);
        const centers = controls.map((bounds) =>
          bounds ? bounds.y + bounds.height / 2 : Number.NaN,
        );
        expect(Math.max(...centers) - Math.min(...centers)).toBeLessThanOrEqual(
          2,
        );

        const layout = await editor.evaluate((element) => {
          const bounds = element.getBoundingClientRect();
          const columns = [...element.children].slice(0, 3).map((column) => {
            const { left, right, top } = column.getBoundingClientRect();
            return { left, right, top };
          });
          const footer = document.querySelector('footer');
          const footerTop =
            footer?.getBoundingClientRect().top ?? window.innerHeight;

          return {
            bottomGap: Math.round(footerTop - bounds.bottom),
            fits: columns.every((column) => column.right <= bounds.right + 1),
            sameRow: columns.every(
              (column) => Math.abs(column.top - bounds.top) <= 1,
            ),
          };
        });
        expect(layout.bottomGap).toBeGreaterThanOrEqual(0);
        expect(layout.bottomGap).toBeLessThanOrEqual(24);
        expect(layout.fits).toBe(true);
        expect(layout.sameRow).toBe(true);
      }).toPass({ timeout: 10_000 });
    });
  }

  await test.step('更窄的窗口可以滚动到属性配置', async () => {
    await page.setViewportSize({ height: 720, width: 960 });
    await expect(save).toBeInViewport({ ratio: 0.99 });
    await moduleSettings.scrollIntoViewIfNeeded();
    await expect(moduleSettings).toBeInViewport({ ratio: 0.99 });
  });

  await test.step('更多菜单保留方案操作并遵循草稿状态', async () => {
    await page.setViewportSize({ height: 720, width: 1280 });
    await more.click();
    await expect(settings).toBeEnabled();
    await expect(
      page.getByRole('menuitem', { name: '新建方案' }),
    ).toBeEnabled();
    await expect(copy).toBeDisabled();
    await expect(
      page.getByRole('menuitem', { name: '设为当前' }),
    ).toBeDisabled();
    await expect(remove).toBeDisabled();

    await settings.click();
    const settingsDialog = page.getByRole('dialog', { name: '方案设置' });
    await expect(settingsDialog).toBeVisible();
    await page.keyboard.press('Escape');
    await expect(settingsDialog).toBeHidden();
  });

  await test.step('可搜索切换内置方案并返回列表', async () => {
    await selectScheme.fill('系统默认首页');
    await page
      .locator('.ant-select-dropdown:visible')
      .getByText(/^系统默认首页(?:（当前使用）)?$/)
      .click();
    await expect(save).toBeDisabled();

    await more.click();
    await expect(copy).toBeEnabled();
    await expect(remove).toBeDisabled();
    await more.click();
    await returnToList.click();
    await expect(
      page.getByText('首页装修方案列表', { exact: true }),
    ).toBeVisible();
  });
});

const sharedEditorCases = [
  {
    action: '添加导航项',
    panel: '.property-panel',
    title: '底部导航',
    type: 'tabbar',
  },
  {
    action: '用户信息',
    panel: '.component-library',
    title: '个人中心',
    type: 'profile',
  },
  {
    action: '添加入口',
    panel: '.floating-entry-panel',
    title: '悬浮按钮',
    type: 'floating',
  },
];

for (const { action, panel, title, type } of sharedEditorCases) {
  test(`${title}使用单行方案工具栏并保留编辑入口`, async ({ page }) => {
    await page.goto('/auth/login?e2e=1');
    await authLogin(page);
    await expect(page).not.toHaveURL(/\/auth\/login/);

    await page.goto(`/client/decorate/${type}`);
    const listHeader = page.locator('.decorate-card-title');
    await expect(listHeader.getByText(`${title}方案列表`)).toBeVisible();
    await listHeader.getByRole('button', { name: '新建方案' }).click();

    const editor = page.locator(`.decorate-editor--${type}`);
    const canvas = editor.locator('.preview-canvas-panel');
    const toolbar = canvas.locator('.decorate-scheme-actions');
    const save = toolbar.getByRole('button', { name: /^保\s*存$/ });
    const controls = [
      toolbar.getByRole('button', { name: '返回列表' }),
      toolbar.getByRole('combobox', { name: '切换方案' }),
      toolbar.getByRole('button', { name: /^更\s*多$/ }),
      save,
    ];

    await expect(toolbar).toBeVisible();
    await expect(
      page.locator('.decorate-page--editor .decorate-top'),
    ).toHaveCount(0);
    await expect(save).toBeEnabled();
    await expect(
      canvas.getByRole('button', { exact: true, name: action }),
    ).toHaveCount(0);
    await expect(
      editor.locator(panel).getByRole('button', { exact: true, name: action }),
    ).toBeEnabled();

    for (const viewport of [
      { height: 720, width: 1280 },
      { height: 768, width: 1366 },
    ]) {
      await page.setViewportSize(viewport);
      await expect(save).toBeInViewport({ ratio: 0.99 });
      await expect(async () => {
        const bounds = await Promise.all(
          controls.map((control) => control.boundingBox()),
        );
        const centers = bounds.map((rect) =>
          rect ? rect.y + rect.height / 2 : Number.NaN,
        );
        expect(Math.max(...centers) - Math.min(...centers)).toBeLessThanOrEqual(
          2,
        );
      }).toPass({ timeout: 10_000 });
    }

    await page.setViewportSize({ height: 720, width: 800 });
    await expect(save).toBeInViewport({ ratio: 0.99 });
  });
}
