<?php
declare(strict_types=1);

namespace app\service\upload;

use app\model\upload\UploadAssetLocation;

/**
 * 识别项目旧版演示素材，供后台装修保存与客户端发布配置共用。
 */
class LegacyDecorationAssets
{
    private const RENAMED_FILES = [
        48 => 'decorate-banner-market.png',
        49 => 'decorate-banner-member.png',
        50 => 'decorate-banner-home.png',
        51 => 'decorate-nav-digital.png',
        52 => 'decorate-nav-beauty.png',
        53 => 'decorate-nav-fashion.png',
        54 => 'decorate-nav-home.png',
        55 => 'decorate-nav-food.png',
        56 => 'decorate-nav-sport.png',
        57 => 'decorate-cube-new.png',
        58 => 'decorate-cube-picks.png',
        59 => 'decorate-cube-member.png',
        60 => 'decorate-cube-sale.png',
        61 => 'decorate-entry-category.png',
    ];

    private const PROFILE_FILES = [
        'profile-order-pay.svg',
        'profile-order-ship.svg',
        'profile-order-receive.svg',
        'profile-order-refund.svg',
        'profile-service-address.svg',
        'profile-service-settings.svg',
        'profile-service-support.svg',
    ];

    private const BANNER_FILES = [
        6 => 'banner-digital.png',
        7 => 'banner-fashion.png',
        8 => 'banner-home.png',
        41 => 'tshirt.png',
    ];

    private const NAV_FILES = [
        15 => 'cat-food.png',
        16 => 'cat-furniture.png',
        20 => 'cat-smartphone.png',
        23 => 'cat-womenswear.png',
        40 => 'sofa-01-main.jpg',
        46 => 'vanity-01-main.png',
        47 => 'watch-01-main.png',
    ];

    private const REFERENCE_FIELDS = [
        'asset_id', 'id', 'image', 'image_url', 'imageUrl', 'icon_image', 'iconImage',
        'background_image', 'backgroundImage', 'url', 'path', 'src',
        'full_url', 'fullUrl', 'preview_url', 'previewUrl',
    ];

    /** 使用现有素材解析服务核验存储位置。 */
    public function __construct(private readonly AssetResolver $resolver)
    {
    }

    /**
     * 批量核验可能撞号的素材。已存在的普通素材用空字符串标记，以忽略其旧预览地址。
     *
     * @param array<mixed> $schemas
     * @return array<int, string> 素材 ID 对应的旧演示文件名
     */
    public function resolveFiles(array $schemas): array
    {
        $expected = self::RENAMED_FILES + self::BANNER_FILES + self::NAV_FILES;
        $ids = [];
        array_walk_recursive($schemas, static function (mixed $value, int|string $key) use ($expected, &$ids): void {
            if (!is_int($key) && !in_array($key, self::REFERENCE_FIELDS, true)) {
                return;
            }
            $id = self::referenceId($value);
            if (isset($expected[$id])) {
                $ids[$id] = $id;
            }
        });
        if ($ids === []) {
            return [];
        }

        $files = [];
        foreach ($this->resolver->resolve(array_values($ids)) as $id => $asset) {
            $path = 'static/demo/' . $expected[$id];
            $files[$id] = ($asset['driver'] ?? '') === UploadAssetLocation::DRIVER_STATIC
                && ltrim((string) ($asset['path'] ?? ''), '/') === $path
                ? $expected[$id]
                : '';
        }

        return $files;
    }

    /**
     * 将已经迁移的演示图片替换为当前公共素材路径。
     *
     * @param array<int, string> $resolvedFiles
     */
    public static function replace(mixed $image, array $resolvedFiles): mixed
    {
        $file = self::file($image, $resolvedFiles);
        if (in_array($file, self::RENAMED_FILES, true) || in_array($file, self::PROFILE_FILES, true)) {
            return 'static/decorate/' . $file;
        }
        return $image;
    }

    /**
     * 判断素材是否属于旧轮播图的占位素材。
     *
     * @param array<int, string> $resolvedFiles
     */
    public static function isBannerPlaceholder(mixed $image, array $resolvedFiles): bool
    {
        return in_array(self::file($image, $resolvedFiles), self::BANNER_FILES, true);
    }

    /**
     * 判断素材是否属于旧导航的占位素材。
     *
     * @param array<int, string> $resolvedFiles
     */
    public static function isNavPlaceholder(mixed $image, array $resolvedFiles): bool
    {
        return in_array(self::file($image, $resolvedFiles), self::NAV_FILES, true);
    }

    /**
     * 优先按真实存储记录识别，兼容历史配置中的明确演示路径。
     *
     * @param array<int, string> $resolvedFiles
     */
    private static function file(mixed $image, array $resolvedFiles): string
    {
        $reference = is_array($image) ? ($image['asset_id'] ?? $image['id'] ?? $image['url'] ?? '') : $image;
        $id = self::referenceId($reference);
        if (array_key_exists($id, $resolvedFiles)) {
            return $resolvedFiles[$id];
        }

        $values = is_array($image) ? array_intersect_key($image, array_flip(self::REFERENCE_FIELDS)) : [$image];
        foreach ($values as $value) {
            if (!is_string($value)) {
                continue;
            }
            $path = parse_url(str_replace('\\', '/', trim($value)), PHP_URL_PATH);
            $path = ltrim((string) $path, '/');
            if (str_starts_with($path, 'static/demo/')) {
                return substr($path, strlen('static/demo/'));
            }
        }

        return '';
    }

    /**
     * 识别装修字段中可能指向素材的整数格式。
     */
    private static function referenceId(mixed $value): int
    {
        return is_int($value) || (is_string($value) && ctype_digit(trim($value))) ? (int) $value : 0;
    }
}
