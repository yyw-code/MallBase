const tabbarAssets = import.meta.glob<string>(
  '../../../../../../../uniapp/static/images/tabbar/*.png',
  { eager: true, import: 'default', query: '?url' },
);

/** 返回小程序包内的默认图标路径，可用于保存装修方案。 */
export function getTabbarStaticImagePath(key: string, active = false) {
  return `static/images/tabbar/${key}${active ? '-active' : ''}.png`;
}

/** 把小程序包内的图标路径转换为后台可访问的打包资源地址。 */
export function resolveTabbarStaticImageUrl(value: unknown) {
  if (typeof value !== 'string') return '';
  const path = value.replace(/^\/+/, '');
  if (!path.startsWith('static/images/tabbar/')) return '';
  return tabbarAssets[`../../../../../../../uniapp/${path}`] || '';
}
