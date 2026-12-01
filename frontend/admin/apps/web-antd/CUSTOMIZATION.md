# 后台应用层定制

## 管理员登录

后台登录入口为 `/auth/login`。`src/views/_core/authentication/login.vue` 使用 `@vben/common-ui` 的 `AuthenticationLogin`，由应用层提供账号、密码、滑块验证和表单提交逻辑。`src/layouts/basic.vue` 在会话过期时复用同一份登录表单。

`src/store/auth.ts` 调用 `src/api/core/auth.ts` 的 `loginApi()` 登录，通过 `getCurrentAdminInfoApi()` 获取管理员资料，再更新用户状态。接口返回的管理员类型为 `AuthApi.CurrentAdminInfo`。

## 管理员账号维护

安装时创建首个管理员。具备对应权限的管理员可在“管理员管理”中创建账号、为普通管理员重置密码。管理员可在个人中心输入旧密码修改自己的密码。
