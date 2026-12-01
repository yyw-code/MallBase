import { flushPromises, mount } from '@vue/test-utils';

import { expect, it, vi } from 'vitest';

import ProfilePage from '../../src/views/_core/profile/index.vue';

vi.mock('#/modules/user', () => ({
  useUserStore: () => ({ userInfo: null }),
}));
vi.mock('@vben/preferences', () => ({
  preferences: { app: { defaultAvatar: '' } },
}));
vi.mock('../../src/views/_core/profile/base-setting.vue', () => ({
  default: { template: '<div data-testid="basic-form" />' },
}));
vi.mock('../../src/views/_core/profile/password-setting.vue', () => ({
  default: { template: '<div data-testid="password-form" />' },
}));

it('shows the administrator profile and switches between the two available settings', async () => {
  const page = mount(ProfilePage);
  try {
    const tabs = page.findAll('[role="menuitem"]');
    expect(tabs.map((tab) => tab.text())).toEqual(['基本设置', '修改密码']);
    expect(page.get('[data-testid="basic-form"]').isVisible()).toBe(true);

    await page.get('[role="menuitem"]:last-child').trigger('click');
    await flushPromises();
    expect(page.get('[data-testid="password-form"]').isVisible()).toBe(true);
    expect(page.find('[data-testid="basic-form"]').exists()).toBe(false);

    await page.get('[role="menuitem"]:first-child').trigger('click');
    await flushPromises();
    expect(page.get('[data-testid="basic-form"]').isVisible()).toBe(true);
    expect(page.find('[data-testid="password-form"]').exists()).toBe(false);
  } finally {
    page.unmount();
  }
});
