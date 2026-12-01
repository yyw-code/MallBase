<?php

declare(strict_types=1);

namespace app\service\client;

use EasyWeChat\Kernel\HttpClient\RequestUtil;
use EasyWeChat\MiniApp\Application as MiniAppApplication;
use EasyWeChat\OfficialAccount\Application as OfficialAccountApplication;
use mall_base\exception\BusinessException;
use Swoole\Coroutine;
use Swoole\Runtime;
use Symfony\Component\HttpClient\NativeHttpClient;

/**
 * EasyWeChat Application 工厂
 *
 * 设计要点:
 *  - 每次调用返回一个 **新实例**，遵守 thinkPHP/architecture-layering 的无状态规范。
 *    避免 Swoole 常驻进程下 SDK 内部状态(如 token、http client)跨请求污染
 *  - 配置来源:mb_setting(数据库),通过全局 getSystemSetting() 读取并经 Redis 缓存,
 *    后台改完即时生效;不读 .env / config/wechat.php
 *  - 缺少 AppID/AppSecret 时立刻抛 BusinessException,不让 SDK 用空字符串去发请求
 */
class WechatAppFactory
{

    /**
     * 构造本次请求的小程序 Application，按当前协程的 cURL 支持选择传输。
     *
     * @throws BusinessException 缺少 AppID/AppSecret
     */
    public function miniApp(): MiniAppApplication
    {
        $appId = trim((string) getSystemSetting('wechat_mini_appid', ''));
        $appSecret = trim((string) getSystemSetting('wechat_mini_secret', ''));
        $this->assertCredentials($appId, $appSecret, '微信小程序');

        $app = new MiniAppApplication([
            'app_id' => $appId,
            'secret' => $appSecret,
        ]);
        if (defined('SWOOLE_HOOK_CURL') && Coroutine::getCid() > 0) {
            $hooks = Runtime::getHookFlags();
            $nativeCurl = defined('SWOOLE_HOOK_NATIVE_CURL') && ($hooks & SWOOLE_HOOK_NATIVE_CURL);
            if (($hooks & SWOOLE_HOOK_CURL) && !$nativeCurl) {
                // 模拟 cURL 缺少 HTTP/2 和 CURLOPT_SHARE。streams 保留 SDK User-Agent 与默认 TLS 校验。
                $options = RequestUtil::formatDefaultOptions(['base_uri' => 'https://api.weixin.qq.com/']);
                $app->setHttpClient(new NativeHttpClient($options));
            }
        }
        return $app;
    }

    /**
     * 构造公众号 Application
     *
     * @throws BusinessException 缺少 AppID/AppSecret
     */
    public function officialAccount(): OfficialAccountApplication
    {
        $appId = trim((string) getSystemSetting('wechat_offi_appid', ''));
        $appSecret = trim((string) getSystemSetting('wechat_offi_secret', ''));
        $this->assertCredentials($appId, $appSecret, '微信公众号');

        $config = [
            'app_id' => $appId,
            'secret' => $appSecret,
        ];

        $token = (string) getSystemSetting('wechat_offi_token', '');
        if ($token !== '') {
            $config['token'] = $token;
        }
        $aesKey = (string) getSystemSetting('wechat_offi_aes_key', '');
        if ($aesKey !== '') {
            $config['aes_key'] = $aesKey;
        }

        return new OfficialAccountApplication($config);
    }

    /**
     * 公众号 OAuth 强制头像昵称模式开关
     *
     * 关闭时使用 snsapi_base 仅取 openid;开启时使用 snsapi_userinfo 拉头像/昵称
     */
    public function officialOauthScope(): string
    {
        return in_array((string) getSystemSetting('wechat_offi_force_userinfo', '0'), ['1', 'true', 'on', 'yes'], true)
            ? 'snsapi_userinfo'
            : 'snsapi_base';
    }

    /**
     * 生成公众号 OAuth 授权地址。
     *
     * 前端只传回调地址，AppID 与 scope 均由后端配置决定，避免把公众号凭据扩散到客户端配置接口。
     */
    public function officialOauthUrl(string $redirectUri, string $state = 'login'): string
    {
        $appId = trim((string) getSystemSetting('wechat_offi_appid', ''));
        if ($appId === '') {
            throw new BusinessException('微信公众号 AppID 未配置,请在后台「设置 → 微信配置」中填写');
        }

        $state = preg_replace('/[^A-Za-z0-9_-]/', '', $state) ?: 'login';
        $query = http_build_query([
            'appid' => $appId,
            'redirect_uri' => $redirectUri,
            'response_type' => 'code',
            'scope' => $this->officialOauthScope(),
            'state' => $state,
        ]);

        return 'https://open.weixin.qq.com/connect/oauth2/authorize?' . $query . '#wechat_redirect';
    }

    private function assertCredentials(string $appId, string $secret, string $label): void
    {
        if ($appId === '' || $secret === '') {
            throw new BusinessException(sprintf('%s 配置未完成,请在后台「设置 → 微信配置」中填写 AppID 与 AppSecret', $label));
        }
    }
}
