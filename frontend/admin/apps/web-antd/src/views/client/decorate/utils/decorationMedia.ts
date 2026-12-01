const MEDIA_FIELDS = new Set([
  'active_icon',
  'activeIcon',
  'background_image',
  'backgroundImage',
  'icon',
  'icon_image',
  'icon_path',
  'iconImage',
  'iconPath',
  'image',
  'image_url',
  'imageUrl',
  'selected_icon',
  'selected_icon_path',
  'selectedIcon',
  'selectedIconPath',
]);

const PREVIEW_FIELDS = new Set([
  'full_url',
  'fullUrl',
  'preview_goods',
  'preview_url',
  'previewGoods',
  'previewUrl',
]);

/** 将上传控件的值转成装修方案保存所用的素材 ID 或兼容路径。 */
export function toDecorationAssetValue(value: unknown): number | string {
  if (value && typeof value === 'object') {
    const file = value as Record<string, unknown>;
    return (
      toDecorationAssetValue(file.asset_id) ||
      toDecorationAssetValue(
        file.url || file.path || file.image || file.src || file.response,
      )
    );
  }
  if (typeof value === 'number') {
    return Number.isSafeInteger(value) && value > 0 ? value : '';
  }
  if (typeof value !== 'string') return '';
  const path = value.trim();
  if (/^\d+$/.test(path)) {
    const id = Number(path);
    return id > 0 ? (Number.isSafeInteger(id) ? id : path) : '';
  }
  return path.startsWith('blob:') ? '' : path;
}

/** 只转换已知媒体字段，保留方案结构、列表顺序和跳转配置。 */
export function serializeDecorationMedia(value: unknown): unknown {
  if (Array.isArray(value)) {
    return value.map((item) => serializeDecorationMedia(item));
  }
  if (!value || typeof value !== 'object') return value;

  return Object.fromEntries(
    Object.entries(value)
      .filter(
        ([key]) =>
          !PREVIEW_FIELDS.has(key) && !/(?:_full_url|FullUrl)$/.test(key),
      )
      .map(([key, item]) => [
        key,
        MEDIA_FIELDS.has(key)
          ? toDecorationAssetValue(item)
          : serializeDecorationMedia(item),
      ]),
  );
}
