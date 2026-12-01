import assert from 'node:assert/strict'
import { readFileSync } from 'node:fs'
import test from 'node:test'

const source = (path) => readFileSync(new URL(path, import.meta.url), 'utf8')

test('the app keeps its launch configuration and drops the upgrade page and probe', () => {
  const app = source('../App.vue')
  assert.match(app, /appStore\.fetchBasicConfig\(\)/)
  assert.doesNotMatch(app, /fetchMaintenanceStatus/)
  assert.doesNotMatch(source('../pages.json'), /"path": "pages\/system\/maintenance"/)
})

const requestSource = source('../api/request.js')
  .replace(/^import [^\r\n]*\r?\n/gm, '')
  .replace(/^export /gm, '')
const clientSources = {
  uniapp: requestSource.replace(/\/\/ #ifdef MP-WEIXIN[\s\S]*?\/\/ #endif/g, ''),
  wechat_miniapp: requestSource,
}

for (const [clientType, clientSource] of Object.entries(clientSources)) {
  test(`${clientType} handles ordinary requests and uploads without the upgrade page`, async () => {
    const toasts = []
    let response = { statusCode: 200, data: { code: 200, data: { id: 1 } } }
    const mockResponse = ({ header, success }) => {
      assert.equal(header['X-MallBase-Client'], clientType)
      success(response)
    }
    const uni = {
      getStorageSync: () => '',
      request: mockResponse,
      uploadFile: mockResponse,
      showToast: ({ title }) => toasts.push(title),
      reLaunch: () => assert.fail('the retired upgrade page must not open'),
    }
    const execute = new Function('uni', 'config', `${clientSource}\nreturn { request, uploadFile }`)
    const { request, uploadFile } = execute(uni, { baseUrl: 'https://example.test' })

    assert.deepEqual(await request({ url: '/products' }), { id: 1 })
    assert.deepEqual(await uploadFile('/upload', '/tmp/image.png'), { id: 1 })

    response = {
      statusCode: 503,
      data: {
        code: 503,
        message: '服务暂不可用',
        data: { reason: 'SYSTEM_MAINTENANCE' },
      },
    }
    await assert.rejects(request({ url: '/products' }), /服务暂不可用/)
    await assert.rejects(uploadFile('/upload', '/tmp/image.png'), /服务暂不可用/)
    assert.deepEqual(toasts, ['服务暂不可用', '服务暂不可用'])
  })
}
