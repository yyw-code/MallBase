import assert from 'node:assert/strict';
import test from 'node:test';

import {
  serializeDecorationMedia,
  toDecorationAssetValue,
} from '../../src/views/client/decorate/utils/decorationMedia.ts';

test('装修素材优先保存素材 ID，兼容原有路径', () => {
  assert.equal(
    toDecorationAssetValue({
      asset_id: 48,
      full_url: 'https://cdn.example.test/new-home.png',
      url: 'uploads/client/new-home.png',
    }),
    48,
  );
  assert.equal(toDecorationAssetValue('52'), 52);
  assert.equal(
    toDecorationAssetValue({ url: 'static/images/tabbar/home.png' }),
    'static/images/tabbar/home.png',
  );
  assert.equal(
    toDecorationAssetValue({ full_url: 'https://cdn.example.test/image.png' }),
    '',
  );
  assert.equal(
    toDecorationAssetValue('blob:https://admin.example.test/image'),
    '',
  );
});

test('装修页面背景、轮播和个人中心图标保存时保留顺序与业务字段', () => {
  const schema = {
    modules: [
      {
        props: {
          items: [
            {
              image: { asset_id: 47, name: '产品', url: '47' },
              image_full_url: 'https://cdn.example.test/upload.jpg',
              path: '/pages-sub/goods/detail?id=47',
            },
            {
              image: { url: '/uploads/banner.png' },
              path: '/pages/cart/index',
            },
          ],
          preview_goods: [{ id: 1 }],
          textStyles: { title: { backgroundImage: { asset_id: 55 } } },
        },
        type: 'banner',
      },
      {
        props: {
          items: [{ image: '', imageRemoved: true, title: '联系客服' }],
        },
        type: 'serviceMenu',
      },
    ],
    pageStyle: {
      background_image: {
        full_url: 'https://cdn.example.test/bg.png',
        url: '59',
      },
    },
    target: { name: '导航目标', url: '/pages/index/index' },
  };

  assert.deepEqual(serializeDecorationMedia(schema), {
    modules: [
      {
        props: {
          items: [
            { image: 47, path: '/pages-sub/goods/detail?id=47' },
            { image: '/uploads/banner.png', path: '/pages/cart/index' },
          ],
          textStyles: { title: { backgroundImage: 55 } },
        },
        type: 'banner',
      },
      schema.modules[1],
    ],
    pageStyle: { background_image: 59 },
    target: schema.target,
  });
  assert.equal(schema.modules[0].props.items[0].image.asset_id, 47);
});
