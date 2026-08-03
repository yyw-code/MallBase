/* eslint-disable test/no-import-node-test */
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import test from 'node:test';

const source = readFileSync(
  new URL('../../src/views/client/config/index.vue', import.meta.url),
  'utf8',
);
const schemaSource = readFileSync(
  new URL(
    '../../../../../../backend/install/data/schema/03_mb_setting.sql',
    import.meta.url,
  ),
  'utf8',
);
const catalogApiSource = readFileSync(
  new URL('../../src/api/client/customer-service.ts', import.meta.url),
  'utf8',
);
const catalogServiceSource = readFileSync(
  new URL(
    '../../../../../../backend/app/service/admin/client/CustomerServiceCatalogService.php',
    import.meta.url,
  ),
  'utf8',
);

test('customer-service payload only submits persisted setting fields', () => {
  assert.doesNotMatch(source, /customer_service_client_enabled\s*:/);
});

test('customer-service form accepts current context credentials without generating them', () => {
  assert.match(source, /customer_service_context_key_id:\s*''/);
  assert.match(source, /v-model:value="form\.customer_service_context_key_id"/);
  assert.match(source, /Customer Service[^。]*一次性/);
  assert.doesNotMatch(
    source,
    /fillRandomSecret\(\s*'customer_service_context_secret'/,
  );
  assert.match(
    source,
    /v-model:value="form\.customer_service_context_ttl"[\s\S]{0,160}:max="300"/,
  );
  assert.match(
    source,
    /fillRandomSecret\(\s*'customer_service_connector_secret'/,
  );
});

test('customer-service schema stores the strict key id and ttl contract', () => {
  assert.match(schemaSource, /'customer_service_context_key_id'/);
  assert.match(schemaSource, /\^ctx_\[A-Za-z0-9_-\]\{20,64\}\$/);
  assert.doesNotMatch(
    schemaSource,
    /'customer_service_context_key_id'[^\n]*"type":"required"/,
  );
  assert.match(
    schemaSource,
    /'customer_service_context_ttl'[^\n]*"type":"max","value":300/,
  );
  assert.doesNotMatch(
    schemaSource,
    /'customer_service_context_ttl'[^\n]*"type":"max","value":3600/,
  );
  assert.match(schemaSource, /Customer Service[^\n]*一次性/);
});

test('customer-service catalog is loaded from the protected MallBase API', () => {
  assert.match(
    catalogApiSource,
    /requestClient\.get<CustomerServiceCatalogApi\.Catalog>\(\s*'\/client\/config\/customer-service\/catalog'/,
  );
  assert.match(source, /getCustomerServiceCatalogApi\(\)/);
  assert.match(
    source,
    /JSON\.stringify\(customerServiceCatalog\.value,\s*null,\s*2\)/,
  );
  assert.match(
    catalogServiceSource,
    /'schema'\s*=>\s*'customer-service\.connector-catalog'/,
  );
  assert.match(catalogServiceSource, /getSystemSetting\('site_url',\s*''\)/);
  assert.doesNotMatch(
    catalogServiceSource,
    /getSystemSettingGroup|request\(\)|->header\(|->domain\(/,
  );
});

test('customer-service catalog copy and download use the complete backend JSON', () => {
  assert.match(source, /navigator\.clipboard\.writeText\(catalogJson\.value\)/);
  assert.match(source, /downloadBlob\([\s\S]{0,160}catalogJson\.value/);
  assert.match(source, /mallbase-customer-service-catalog-\$\{version\}\.json/);
  assert.match(source, /复制完整 JSON/);
  assert.match(source, /下载 JSON/);

  for (const toolCode of [
    'mallbase.product.search',
    'mallbase.product.summary',
    'mallbase.order.search',
    'mallbase.order.summary',
    'mallbase.user.summary',
    'mallbase.order.add_remark',
    'mallbase.order.ship',
    'mallbase.refund.approve',
    'mallbase.refund.reject',
  ]) {
    assert.doesNotMatch(source, new RegExp(toolCode.replaceAll('.', '\\.')));
  }
});

test('customer-service catalog export is blocked until site_url is configured', () => {
  assert.match(
    source,
    /Boolean\(customerServiceCatalog\.value\?\.platform\.baseUrl\.trim\(\)\)/,
  );
  assert.match(
    source,
    /:disabled="!catalogExportReady"[\s\S]{0,180}复制完整 JSON/,
  );
  assert.match(source, /:disabled="!catalogExportReady"[\s\S]{0,180}下载 JSON/);
  assert.match(source, /站点域名（site_url）未配置/);
  assert.match(source, /安全的 HTTP\/HTTPS 地址/);
  assert.match(source, /清单不会从请求头推断地址/);
  assert.match(
    catalogServiceSource,
    /throw new BusinessException\([\s\S]{0,160}site_url[\s\S]{0,160}422/,
  );
});
