<?php
declare(strict_types=1);

namespace Tests\Unit\Upload;

use app\service\upload\AssetHydrator;
use app\service\upload\AssetIdNormalizer;
use app\service\upload\AssetResolver;
use app\service\upload\LegacyDecorationAssets;
use PHPUnit\Framework\TestCase;

final class AssetHydratorDecorationTest extends TestCase
{
    /** 核验旧演示 ID 的真实路径，并保留已上传或来源未知的素材。 */
    public function testLegacyReferencesAreIdentifiedFromTheirStorageLocation(): void
    {
        $resolver = $this->createMock(AssetResolver::class);
        $resolver->expects($this->once())
            ->method('resolve')
            ->with([48, 49, 51, 6, 15])
            ->willReturn([
                48 => ['driver' => 'static', 'path' => 'static/demo/decorate-banner-market.png'],
                49 => ['driver' => 'local', 'path' => 'static/demo/decorate-banner-member.png'],
                6 => ['driver' => 'local', 'path' => 'user-banner.png'],
                15 => ['driver' => 'static', 'path' => 'static/demo/cat-food.png'],
            ]);
        $assets = new LegacyDecorationAssets($resolver);
        $uploaded = ['asset_id' => 49, 'full_url' => 'https://example.com/static/demo/decorate-banner-member.png'];
        $files = $assets->resolveFiles([
            'items' => [48, $uploaded, ['image' => '51'], ['image' => 6], ['image' => 15]],
            'modules' => [['image' => 48]],
        ]);

        $this->assertSame('static/decorate/decorate-banner-market.png', $assets::replace(48, $files));
        $this->assertSame($uploaded, $assets::replace($uploaded, $files));
        $this->assertSame('51', $assets::replace('51', $files));
        $this->assertFalse($assets::isBannerPlaceholder(6, $files));
        $this->assertTrue($assets::isNavPlaceholder(15, $files));
        $this->assertSame(
            'static/decorate/profile-order-pay.svg',
            $assets::replace('https://example.com/static/demo/profile-order-pay.svg?version=2', $files)
        );
        $this->assertSame(
            'https://example.com/uploads/static/demo/profile-order-pay.svg',
            $assets::replace('https://example.com/uploads/static/demo/profile-order-pay.svg', $files)
        );
    }

    /** 素材回显同时兼容旧方案的驼峰字段和新方案的下划线字段。 */
    public function testHydratesNumericDecorationReferencesInCamelCaseFields(): void
    {
        $resolver = $this->createMock(AssetResolver::class);
        $resolver->expects($this->once())
            ->method('resolve')
            ->with([48, 51])
            ->willReturn([
                48 => ['full_url' => '/uploads/background.png', 'name' => 'background.png'],
                51 => ['full_url' => 'https://cdn.example.com/icon.png', 'name' => 'icon.png'],
            ]);
        $hydrator = new AssetHydrator($resolver, new AssetIdNormalizer());
        $schema = $hydrator->hydrateDecorationSchema([
            'textStyles' => ['title' => ['backgroundImage' => 48]],
            'iconImage' => 51,
            'selected_icon' => 51,
        ]);

        $this->assertSame([
            'url' => '48',
            'full_url' => '/uploads/background.png',
            'name' => 'background.png',
            'asset_id' => 48,
        ], $schema['textStyles']['title']['backgroundImage']);
        $this->assertSame('https://cdn.example.com/icon.png', $schema['iconImage']['full_url']);
        $this->assertSame($schema['iconImage'], $schema['selected_icon']);
    }

    public function testHydratesSharedStaticPathsWithoutChangingSemanticIcons(): void
    {
        $resolver = $this->createMock(AssetResolver::class);
        $resolver->expects($this->once())
            ->method('resolve')
            ->with([])
            ->willReturn([]);

        $hydrator = $this->getMockBuilder(AssetHydrator::class)
            ->setConstructorArgs([$resolver, new AssetIdNormalizer()])
            ->onlyMethods(['fullUrl'])
            ->getMock();
        $hydrator->expects($this->exactly(2))
            ->method('fullUrl')
            ->willReturnCallback(
                static fn(mixed $value): string => 'https://preview.example.com/' . ltrim((string) $value, '/')
            );

        $schema = $hydrator->hydrateDecorationSchema([
            'profile' => [
                'image' => 'static/decorate/profile-order-pay.svg',
                'icon' => 'lucide:home',
                'background_image' => '',
            ],
            'floating' => [
                'selected_icon' => [
                    'name' => '购物车',
                    'url' => 'static/decorate/floating/cart.png',
                ],
            ],
            'tabbar' => [
                'icon' => 'static/images/tabbar/home.png',
            ],
            'external' => [
                'icon_image' => '//cdn.example.com/decorate/entry.svg',
            ],
        ]);

        $this->assertSame([
            'url' => 'static/decorate/profile-order-pay.svg',
            'full_url' => 'https://preview.example.com/static/decorate/profile-order-pay.svg',
        ], $schema['profile']['image']);
        $this->assertSame('lucide:home', $schema['profile']['icon']);
        $this->assertSame('', $schema['profile']['background_image']);
        $this->assertSame([
            'name' => '购物车',
            'url' => 'static/decorate/floating/cart.png',
            'full_url' => 'https://preview.example.com/static/decorate/floating/cart.png',
        ], $schema['floating']['selected_icon']);
        $this->assertSame(
            'static/images/tabbar/home.png',
            $schema['tabbar']['icon']
        );
        $this->assertSame([
            'url' => '//cdn.example.com/decorate/entry.svg',
            'full_url' => '//cdn.example.com/decorate/entry.svg',
        ], $schema['external']['icon_image']);
    }
}
