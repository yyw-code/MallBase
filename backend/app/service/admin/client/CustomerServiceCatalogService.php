<?php

declare(strict_types=1);

namespace app\service\admin\client;

use Closure;
use mall_base\base\BaseService;
use mall_base\exception\BusinessException;

/**
 * 生成 MallBase 对接 Customer Service 所需的无密钥完整配置清单。
 *
 * 清单只读取站点公开地址，连接器密钥、上下文凭证和后台配置不会进入导出结果。
 * Catalog 内容在这里集中维护，后台页面只负责展示和导出。
 */
final class CustomerServiceCatalogService extends BaseService
{
    public const CATALOG_VERSION = '2026.08.02.1';

    public const SCHEMA_VERSION = 1;

    /** @var Closure():mixed|null */
    private readonly ?Closure $siteUrlReader;

    public function __construct(?Closure $siteUrlReader = null)
    {
        $this->siteUrlReader = $siteUrlReader;
    }

    /**
     * @return array<string, mixed>
     */
    public function catalog(): array
    {
        return [
            'schema' => 'customer-service.connector-catalog',
            'schemaVersion' => self::SCHEMA_VERSION,
            'catalogVersion' => self::CATALOG_VERSION,
            'platform' => [
                'code' => 'mallbase',
                'name' => 'MallBase',
                'baseUrl' => $this->siteUrl(),
                'healthCheckPath' => '/customer-service/api/v1/health',
                'authentication' => 'HMAC-SHA256',
                'h5Origins' => [],
            ],
            'resourceModels' => $this->resourceModels(),
            'connectorTools' => $this->connectorTools(),
            'workbenchModules' => $this->workbenchModules(),
        ];
    }

    private function siteUrl(): string
    {
        $reader = $this->siteUrlReader
            ?? static fn(): mixed => getSystemSetting('site_url', '');
        $siteUrl = rtrim(trim((string) $reader()), '/');
        $parts = $siteUrl !== '' ? parse_url($siteUrl) : false;
        $scheme = is_array($parts) ? strtolower((string) ($parts['scheme'] ?? '')) : '';
        $host = is_array($parts) ? trim((string) ($parts['host'] ?? '')) : '';
        $hasUnsafeParts = is_array($parts) && (
            isset($parts['user'])
            || isset($parts['pass'])
            || isset($parts['query'])
            || isset($parts['fragment'])
        );

        if (
            $siteUrl === ''
            || filter_var($siteUrl, FILTER_VALIDATE_URL) === false
            || !in_array($scheme, ['http', 'https'], true)
            || $host === ''
            || $hasUnsafeParts
        ) {
            throw new BusinessException(
                '站点域名（site_url）未配置或不是安全的 HTTP/HTTPS 地址',
                422
            );
        }

        return $siteUrl;
    }

    /**
     * @return list<array<string, mixed>>
     */
    private function resourceModels(): array
    {
        return [
            [
                'code' => 'product',
                'name' => '商城商品',
                'baseType' => 'product',
                'description' => 'MallBase 当前可售商品及 SKU 摘要。',
                'summaryToolCode' => 'mallbase.product.summary',
                'idPath' => '$.id',
                'titlePath' => '$.name',
                'statusPath' => '$.status',
                'summaryTemplate' => '{{name}}，价格 {{price}}，库存 {{stock}}',
                'fields' => [
                    $this->field('name', '商品名', '$.name', 'text'),
                    $this->field('subtitle', '副标题', '$.subtitle', 'text'),
                    $this->field('price', '售价', '$.price', 'money'),
                    $this->field('market_price', '市场价', '$.market_price', 'money'),
                    $this->field('stock', '库存', '$.stock', 'number'),
                    $this->field('sales', '销量', '$.sales', 'number'),
                    $this->field('unit', '单位', '$.unit', 'text'),
                    $this->field('is_on_sale', '是否上架', '$.is_on_sale', 'boolean'),
                    $this->field('status', '状态值', '$.status', 'tag'),
                    $this->field('image', '商品图片', '$.image', 'link'),
                ],
                'layout' => [
                    'sections' => [
                        [
                            'id' => 'basic',
                            'title' => '商品信息',
                            'type' => 'keyValue',
                            'fieldKeys' => [
                                'name',
                                'subtitle',
                                'price',
                                'market_price',
                                'stock',
                                'sales',
                                'unit',
                                'is_on_sale',
                                'status',
                            ],
                        ],
                        [
                            'id' => 'skus',
                            'title' => 'SKU',
                            'type' => 'table',
                            'dataPath' => '$.skus',
                            'columns' => [
                                ['title' => '规格', 'path' => '$.spec_values'],
                                ['title' => '售价', 'path' => '$.price'],
                                ['title' => '市场价', 'path' => '$.market_price'],
                                ['title' => '库存', 'path' => '$.stock'],
                                ['title' => '货号', 'path' => '$.sku_code'],
                                ['title' => '状态', 'path' => '$.status'],
                            ],
                        ],
                    ],
                    'canvas' => $this->productCanvas(),
                ],
                'actions' => [
                    [
                        'code' => 'mallbase.open_product',
                        'enabled' => true,
                        'paramMappings' => [
                            [
                                'name' => 'externalId',
                                'sourceType' => 'RESOURCE_FIELD',
                                'source' => 'externalId',
                            ],
                        ],
                    ],
                ],
                'enabled' => true,
            ],
            [
                'code' => 'order',
                'name' => '商城订单',
                'baseType' => 'order',
                'description' => '当前已认证外部用户有权查看的订单、收货、物流和售后摘要。',
                'summaryToolCode' => 'mallbase.order.summary',
                'idPath' => '$.id',
                'titlePath' => '$.sn',
                'statusPath' => '$.status_text',
                'summaryTemplate' => '订单 {{sn}}，{{status_text}}，实付 {{pay_amount}}',
                'fields' => [
                    $this->field('sn', '订单号', '$.sn', 'text'),
                    $this->field('status', '状态值', '$.status', 'tag'),
                    $this->field('status_text', '订单状态', '$.status_text', 'tag'),
                    $this->field('total_amount', '商品总额', '$.total_amount', 'money'),
                    $this->field('freight_amount', '运费', '$.freight_amount', 'money'),
                    $this->field('discount_amount', '优惠金额', '$.discount_amount', 'money'),
                    $this->field('pay_amount', '实付金额', '$.pay_amount', 'money'),
                    $this->field('pay_method_text', '支付方式', '$.pay_method_text', 'text'),
                    $this->field('buyer_remark', '买家留言', '$.buyer_remark', 'text'),
                    $this->field('buyer_nickname', '买家昵称', '$.buyer.nickname', 'text'),
                    $this->field('receiver_name', '收货人', '$.receiver.name', 'text', true),
                    $this->field('receiver_phone', '联系电话', '$.receiver.phone', 'text', true),
                    $this->field('receiver_region', '收货地区', '$.receiver.region', 'text', true),
                    $this->field('receiver_address', '收货地址', '$.receiver.address', 'text', true),
                    $this->field('delivery_type', '发货类型', '$.delivery.type', 'text'),
                    $this->field('delivery_type_text', '发货类型说明', '$.delivery.type_text', 'text'),
                    $this->field('delivery_note', '虚拟发货说明', '$.delivery.note', 'text'),
                    $this->field('logistics_company', '物流公司', '$.delivery.logistics_company', 'text'),
                    $this->field('logistics_sn', '运单号', '$.delivery.logistics_sn', 'text'),
                    $this->field('shipped_at', '发货时间', '$.delivery.shipped_at', 'datetime'),
                ],
                'layout' => [
                    'sections' => [
                        [
                            'id' => 'basic',
                            'title' => '订单信息',
                            'type' => 'keyValue',
                            'fieldKeys' => [
                                'sn',
                                'status_text',
                                'total_amount',
                                'freight_amount',
                                'discount_amount',
                                'pay_amount',
                                'pay_method_text',
                                'buyer_remark',
                                'buyer_nickname',
                            ],
                        ],
                        [
                            'id' => 'receiver',
                            'title' => '收货信息（已脱敏）',
                            'type' => 'keyValue',
                            'fieldKeys' => [
                                'receiver_name',
                                'receiver_phone',
                                'receiver_region',
                                'receiver_address',
                            ],
                        ],
                        [
                            'id' => 'delivery',
                            'title' => '发货信息',
                            'type' => 'keyValue',
                            'fieldKeys' => [
                                'delivery_type_text',
                                'delivery_note',
                                'logistics_company',
                                'logistics_sn',
                                'shipped_at',
                            ],
                        ],
                        [
                            'id' => 'items',
                            'title' => '商品明细',
                            'type' => 'table',
                            'dataPath' => '$.items',
                            'columns' => [
                                ['title' => '商品', 'path' => '$.goods_name'],
                                ['title' => '规格', 'path' => '$.sku_spec'],
                                ['title' => '单价', 'path' => '$.unit_price'],
                                ['title' => '数量', 'path' => '$.quantity'],
                                ['title' => '实付', 'path' => '$.pay_amount'],
                                ['title' => '已退数量', 'path' => '$.refunded_quantity'],
                            ],
                        ],
                        [
                            'id' => 'refunds',
                            'title' => '售后信息',
                            'type' => 'table',
                            'dataPath' => '$.refunds',
                            'columns' => [
                                ['title' => '售后单号', 'path' => '$.sn'],
                                ['title' => '类型', 'path' => '$.type_text'],
                                ['title' => '状态', 'path' => '$.status_text'],
                                ['title' => '退款金额', 'path' => '$.refund_amount'],
                                ['title' => '原因', 'path' => '$.reason'],
                                ['title' => '说明', 'path' => '$.remark'],
                            ],
                        ],
                    ],
                    'canvas' => $this->compactCanvas(
                        '订单',
                        '$.sn',
                        '$.status_text',
                        '$.pay_amount'
                    ),
                ],
                'actions' => [
                    [
                        'code' => 'mallbase.open_order',
                        'enabled' => true,
                        'paramMappings' => [
                            [
                                'name' => 'externalId',
                                'sourceType' => 'RESOURCE_FIELD',
                                'source' => 'externalId',
                            ],
                        ],
                    ],
                ],
                'enabled' => true,
            ],
            [
                'code' => 'user',
                'name' => '商城用户',
                'baseType' => 'user',
                'description' => '仅供客服与 AI 使用的脱敏用户摘要，不开放给访客。',
                'summaryToolCode' => 'mallbase.user.summary',
                'idPath' => '$.id',
                'titlePath' => '$.nickname',
                'statusPath' => '$.status',
                'summaryTemplate' => '{{nickname}}，订单 {{order_count}}，消费 {{paid_amount}}',
                'fields' => [
                    $this->field('username', '用户名', '$.username', 'text'),
                    $this->field('nickname', '昵称', '$.nickname', 'text'),
                    $this->field('mobile', '手机号', '$.mobile', 'text', true),
                    $this->field('email', '邮箱', '$.email', 'text', true),
                    $this->field('status', '状态', '$.status', 'tag'),
                    $this->field('register_type', '注册方式', '$.register_type', 'text'),
                    $this->field('last_login_time', '最近登录', '$.last_login_time', 'datetime'),
                    $this->field('create_time', '注册时间', '$.create_time', 'datetime'),
                    $this->field('order_count', '订单数', '$.order_count', 'number'),
                    $this->field('paid_amount', '累计消费', '$.paid_amount', 'money'),
                ],
                'layout' => [
                    'sections' => [
                        [
                            'id' => 'basic',
                            'title' => '用户信息（联系方式已脱敏）',
                            'type' => 'keyValue',
                            'fieldKeys' => [
                                'username',
                                'nickname',
                                'mobile',
                                'email',
                                'status',
                                'register_type',
                                'last_login_time',
                                'create_time',
                                'order_count',
                                'paid_amount',
                            ],
                        ],
                    ],
                    'canvas' => $this->compactCanvas(
                        '用户',
                        '$.nickname',
                        '$.mobile',
                        '$.paid_amount'
                    ),
                ],
                'actions' => [],
                'enabled' => true,
            ],
        ];
    }

    /**
     * @return list<array<string, mixed>>
     */
    private function connectorTools(): array
    {
        return [
            $this->tool(
                code: 'mallbase.product.search',
                name: '搜索商品',
                description: '按商品名、货号或商品 ID 搜索当前可售的 MallBase 商品。',
                operationType: 'SEARCH',
                resourceCode: 'product',
                riskLevel: 'READ',
                allowedActorTypes: ['VISITOR', 'AGENT', 'AI'],
                inputSchema: [
                    'type' => 'object',
                    'additionalProperties' => false,
                    'properties' => [
                        'keyword' => ['type' => 'string', 'title' => '关键词', 'maxLength' => 120],
                        'limit' => ['type' => 'integer', 'title' => '数量', 'minimum' => 1, 'maximum' => 20],
                    ],
                ],
                endpointPath: '/customer-service/api/v1/products/search',
                method: 'POST',
                requestMapping: ['body' => ['mode' => 'INPUT']],
                responseMapping: ['dataPath' => '$.items', 'collectionKey' => 'items'],
            ),
            $this->tool(
                code: 'mallbase.product.summary',
                name: '查询商品详情',
                description: '读取当前可售商品和 SKU 的客服摘要。',
                operationType: 'DETAIL',
                resourceCode: 'product',
                riskLevel: 'READ',
                allowedActorTypes: ['VISITOR', 'AGENT', 'AI'],
                inputSchema: $this->emptyInputSchema(),
                endpointPath: '/customer-service/api/v1/products/:id/summary',
                method: 'GET',
                requestMapping: $this->resourcePathMapping(),
                responseMapping: ['dataPath' => '$'],
            ),
            $this->tool(
                code: 'mallbase.order.search',
                name: '搜索订单',
                description: '仅查询当前已认证外部用户自己的订单；MallBase 按 HMAC v2 签名身份头强制校验归属。',
                operationType: 'SEARCH',
                resourceCode: 'order',
                riskLevel: 'READ',
                allowedActorTypes: ['VISITOR', 'AGENT', 'AI'],
                inputSchema: [
                    'type' => 'object',
                    'additionalProperties' => false,
                    'properties' => [
                        'keyword' => ['type' => 'string', 'title' => '订单号或商品关键词', 'maxLength' => 120],
                        'limit' => ['type' => 'integer', 'title' => '数量', 'minimum' => 1, 'maximum' => 20],
                    ],
                ],
                endpointPath: '/customer-service/api/v1/orders/search',
                method: 'POST',
                requestMapping: ['body' => ['mode' => 'INPUT']],
                responseMapping: ['dataPath' => '$.items', 'collectionKey' => 'items'],
            ),
            $this->tool(
                code: 'mallbase.order.summary',
                name: '查询订单详情',
                description: '仅读取当前已认证外部用户自己的订单；MallBase 按 HMAC v2 签名身份头强制校验归属。',
                operationType: 'DETAIL',
                resourceCode: 'order',
                riskLevel: 'READ',
                allowedActorTypes: ['VISITOR', 'AGENT', 'AI'],
                inputSchema: $this->emptyInputSchema(),
                endpointPath: '/customer-service/api/v1/orders/:id/summary',
                method: 'GET',
                requestMapping: $this->resourcePathMapping(),
                responseMapping: ['dataPath' => '$'],
            ),
            $this->tool(
                code: 'mallbase.user.summary',
                name: '查询用户详情',
                description: '读取脱敏用户摘要；此接口不具备访客自身归属校验，因此不开放给 VISITOR。',
                operationType: 'DETAIL',
                resourceCode: 'user',
                riskLevel: 'READ',
                allowedActorTypes: ['AGENT', 'AI'],
                inputSchema: $this->emptyInputSchema(),
                endpointPath: '/customer-service/api/v1/users/:id/summary',
                method: 'GET',
                requestMapping: $this->resourcePathMapping(),
                responseMapping: ['dataPath' => '$'],
            ),
            $this->tool(
                code: 'mallbase.order.add_remark',
                name: '添加订单备注',
                description: '向 MallBase 订单写入一条客服内部备注。',
                operationType: 'ACTION',
                resourceCode: 'order',
                riskLevel: 'LOW',
                allowedActorTypes: ['AGENT', 'AI'],
                inputSchema: [
                    'type' => 'object',
                    'additionalProperties' => false,
                    'required' => ['remark'],
                    'properties' => [
                        'remark' => ['type' => 'string', 'title' => '备注', 'minLength' => 1, 'maxLength' => 200],
                        'actorName' => ['type' => 'string', 'title' => '客服名称', 'maxLength' => 30],
                    ],
                ],
                endpointPath: '/customer-service/api/v1/orders/:id/remarks',
                method: 'POST',
                requestMapping: [
                    'pathParams' => $this->resourceIdPathParam(),
                    'body' => [
                        'mode' => 'MAPPED',
                        'fields' => [
                            'remark' => ['source' => 'INPUT', 'path' => '$.remark', 'required' => true],
                            'actor_name' => ['source' => 'INPUT', 'path' => '$.actorName'],
                        ],
                    ],
                ],
                responseMapping: ['dataPath' => '$'],
            ),
            $this->tool(
                code: 'mallbase.order.ship',
                name: '订单发货',
                description: '高风险操作：向 MallBase 提交实体或虚拟订单发货。',
                operationType: 'ACTION',
                resourceCode: 'order',
                riskLevel: 'HIGH',
                allowedActorTypes: ['AGENT', 'AI'],
                inputSchema: [
                    'type' => 'object',
                    'additionalProperties' => false,
                    'required' => ['deliveryType'],
                    'properties' => [
                        'deliveryType' => [
                            'type' => 'string',
                            'title' => '发货类型',
                            'enum' => ['physical', 'virtual'],
                        ],
                        'logisticsPlatform' => ['type' => 'string', 'title' => '物流平台', 'maxLength' => 60],
                        'logisticsCompanyId' => ['type' => 'integer', 'title' => '物流公司 ID', 'minimum' => 1],
                        'logisticsCompanyCode' => ['type' => 'string', 'title' => '物流公司编码', 'minLength' => 1, 'maxLength' => 60],
                        'logisticsCompany' => ['type' => 'string', 'title' => '物流公司', 'minLength' => 1, 'maxLength' => 120],
                        'logisticsSn' => ['type' => 'string', 'title' => '运单号', 'minLength' => 1, 'maxLength' => 120],
                        'deliveryNote' => ['type' => 'string', 'title' => '虚拟发货说明', 'minLength' => 1, 'maxLength' => 255],
                    ],
                    'allOf' => [
                        [
                            'if' => [
                                'properties' => ['deliveryType' => ['const' => 'physical']],
                                'required' => ['deliveryType'],
                            ],
                            'then' => [
                                'required' => ['logisticsSn'],
                                'anyOf' => [
                                    ['required' => ['logisticsCompanyId']],
                                    ['required' => ['logisticsCompanyCode']],
                                    ['required' => ['logisticsCompany']],
                                ],
                            ],
                        ],
                        [
                            'if' => [
                                'properties' => ['deliveryType' => ['const' => 'virtual']],
                                'required' => ['deliveryType'],
                            ],
                            'then' => ['required' => ['deliveryNote']],
                        ],
                    ],
                ],
                endpointPath: '/customer-service/api/v1/orders/:id/ship',
                method: 'POST',
                requestMapping: [
                    'pathParams' => $this->resourceIdPathParam(),
                    'body' => [
                        'mode' => 'MAPPED',
                        'fields' => [
                            'delivery_type' => ['source' => 'INPUT', 'path' => '$.deliveryType', 'required' => true],
                            'logistics_platform' => ['source' => 'INPUT', 'path' => '$.logisticsPlatform'],
                            'logistics_company_id' => ['source' => 'INPUT', 'path' => '$.logisticsCompanyId'],
                            'logistics_company_code' => ['source' => 'INPUT', 'path' => '$.logisticsCompanyCode'],
                            'logistics_company' => ['source' => 'INPUT', 'path' => '$.logisticsCompany'],
                            'logistics_sn' => ['source' => 'INPUT', 'path' => '$.logisticsSn'],
                            'delivery_note' => ['source' => 'INPUT', 'path' => '$.deliveryNote'],
                        ],
                    ],
                ],
                responseMapping: ['dataPath' => '$'],
                requiresHumanApproval: true,
                enabled: false,
            ),
            $this->tool(
                code: 'mallbase.refund.approve',
                name: '同意售后',
                description: '金额相关操作：同意 MallBase 售后申请。',
                operationType: 'ACTION',
                resourceCode: 'order',
                riskLevel: 'FINANCIAL',
                allowedActorTypes: ['AGENT', 'AI'],
                inputSchema: [
                    'type' => 'object',
                    'additionalProperties' => false,
                    'required' => ['refundId'],
                    'properties' => [
                        'refundId' => ['type' => 'string', 'title' => '售后单 ID', 'pattern' => '^[1-9][0-9]{0,18}$'],
                        'adminRemark' => ['type' => 'string', 'title' => '审核备注', 'maxLength' => 255],
                    ],
                ],
                endpointPath: '/customer-service/api/v1/refunds/:id/approve',
                method: 'POST',
                requestMapping: $this->refundRequestMapping(false),
                responseMapping: ['dataPath' => '$'],
                requiresHumanApproval: true,
                enabled: false,
            ),
            $this->tool(
                code: 'mallbase.refund.reject',
                name: '驳回售后',
                description: '高风险操作：驳回 MallBase 售后申请。',
                operationType: 'ACTION',
                resourceCode: 'order',
                riskLevel: 'HIGH',
                allowedActorTypes: ['AGENT', 'AI'],
                inputSchema: [
                    'type' => 'object',
                    'additionalProperties' => false,
                    'required' => ['refundId', 'adminRemark'],
                    'properties' => [
                        'refundId' => ['type' => 'string', 'title' => '售后单 ID', 'pattern' => '^[1-9][0-9]{0,18}$'],
                        'adminRemark' => ['type' => 'string', 'title' => '驳回原因', 'minLength' => 1, 'maxLength' => 255],
                    ],
                ],
                endpointPath: '/customer-service/api/v1/refunds/:id/reject',
                method: 'POST',
                requestMapping: $this->refundRequestMapping(true),
                responseMapping: ['dataPath' => '$'],
                requiresHumanApproval: true,
                enabled: false,
            ),
        ];
    }

    /**
     * @return list<array<string, mixed>>
     */
    private function workbenchModules(): array
    {
        return [
            [
                'code' => 'user',
                'name' => '用户',
                'baseType' => 'user',
                'description' => '自动加载当前登录用户的脱敏摘要。',
                'icon' => 'user',
                'sortOrder' => 10,
                'resourceDefinitionCode' => 'user',
                'searchToolCode' => '',
                'detailToolCode' => 'mallbase.user.summary',
                'defaultQueryPath' => '$.identity.userId',
                'sendable' => false,
                'allowedMessageActorTypes' => [],
                'autoMessageActorTypes' => [],
                'requireDetailOnSelect' => true,
                'routingSkillCodes' => [],
                'autoLoad' => true,
                'enabled' => true,
            ],
            [
                'code' => 'product',
                'name' => '商品',
                'baseType' => 'product',
                'description' => '搜索、查看并发送 MallBase 商品卡片。',
                'icon' => 'package',
                'sortOrder' => 20,
                'resourceDefinitionCode' => 'product',
                'searchToolCode' => 'mallbase.product.search',
                'detailToolCode' => 'mallbase.product.summary',
                'defaultQueryPath' => 'keyword',
                'sendable' => true,
                'allowedMessageActorTypes' => ['VISITOR', 'AGENT'],
                'autoMessageActorTypes' => ['AI'],
                'requireDetailOnSelect' => true,
                'routingSkillCodes' => [],
                'autoLoad' => true,
                'enabled' => true,
            ],
            [
                'code' => 'order',
                'name' => '订单',
                'baseType' => 'order',
                'description' => '搜索、查看并发送当前登录用户自己的订单卡片。',
                'icon' => 'receipt',
                'sortOrder' => 30,
                'resourceDefinitionCode' => 'order',
                'searchToolCode' => 'mallbase.order.search',
                'detailToolCode' => 'mallbase.order.summary',
                'defaultQueryPath' => 'keyword',
                'sendable' => true,
                'allowedMessageActorTypes' => ['VISITOR', 'AGENT'],
                'autoMessageActorTypes' => [],
                'requireDetailOnSelect' => true,
                'routingSkillCodes' => [],
                'autoLoad' => true,
                'enabled' => true,
            ],
        ];
    }

    /**
     * @return array<string, mixed>
     */
    private function field(
        string $key,
        string $label,
        string $path,
        string $valueType,
        bool $sensitive = false
    ): array {
        return [
            'key' => $key,
            'label' => $label,
            'path' => $path,
            'valueType' => $valueType,
            'visible' => true,
            'sensitive' => $sensitive,
        ];
    }

    /**
     * @param list<string> $allowedActorTypes
     * @param array<string, mixed> $inputSchema
     * @param array<string, mixed> $requestMapping
     * @param array<string, mixed> $responseMapping
     * @return array<string, mixed>
     */
    private function tool(
        string $code,
        string $name,
        string $description,
        string $operationType,
        string $resourceCode,
        string $riskLevel,
        array $allowedActorTypes,
        array $inputSchema,
        string $endpointPath,
        string $method,
        array $requestMapping,
        array $responseMapping,
        bool $requiresHumanApproval = false,
        bool $enabled = true
    ): array {
        return [
            'code' => $code,
            'name' => $name,
            'description' => $description,
            'operationType' => $operationType,
            'resourceDefinitionCode' => $resourceCode,
            'resourceType' => $resourceCode,
            'riskLevel' => $riskLevel,
            'requiresLoginUser' => true,
            'requiresHumanApproval' => $requiresHumanApproval,
            'allowedActorTypes' => $allowedActorTypes,
            'inputSchema' => $inputSchema,
            'endpointPath' => $endpointPath,
            'method' => $method,
            'requestMapping' => $requestMapping,
            'responseMapping' => $responseMapping,
            'enabled' => $enabled,
        ];
    }

    /**
     * @return array<string, mixed>
     */
    private function emptyInputSchema(): array
    {
        return [
            'type' => 'object',
            'additionalProperties' => false,
            'properties' => (object) [],
        ];
    }

    /**
     * @return array<string, mixed>
     */
    private function resourcePathMapping(): array
    {
        return [
            'pathParams' => $this->resourceIdPathParam(),
            'body' => ['mode' => 'NONE'],
        ];
    }

    /**
     * @return array<string, array<string, mixed>>
     */
    private function resourceIdPathParam(): array
    {
        return [
            'id' => [
                'source' => 'RESOURCE',
                'path' => '$.externalId',
                'required' => true,
            ],
        ];
    }

    /**
     * @return array<string, mixed>
     */
    private function refundRequestMapping(bool $remarkRequired): array
    {
        return [
            'pathParams' => [
                'id' => [
                    'source' => 'INPUT',
                    'path' => '$.refundId',
                    'required' => true,
                ],
            ],
            'body' => [
                'mode' => 'MAPPED',
                'fields' => [
                    'admin_remark' => [
                        'source' => 'INPUT',
                        'path' => '$.adminRemark',
                        'required' => $remarkRequired,
                    ],
                ],
            ],
        ];
    }

    /**
     * @return array<string, mixed>
     */
    private function productCanvas(): array
    {
        return [
            'version' => 1,
            'width' => 320,
            'height' => 180,
            'components' => [
                [
                    'id' => 'card',
                    'type' => 'panel',
                    'x' => 0,
                    'y' => 0,
                    'width' => 320,
                    'height' => 180,
                    'style' => [
                        'backgroundColor' => '#ffffff',
                        'borderColor' => '#d9e4f2',
                        'borderRadius' => 8,
                    ],
                ],
                [
                    'id' => 'image',
                    'type' => 'image',
                    'x' => 14,
                    'y' => 18,
                    'width' => 86,
                    'height' => 86,
                    'bindingPath' => '$.image',
                    'missingBehavior' => 'placeholder',
                    'style' => ['borderRadius' => 6, 'objectFit' => 'cover'],
                ],
                [
                    'id' => 'title',
                    'type' => 'text',
                    'x' => 112,
                    'y' => 20,
                    'width' => 190,
                    'height' => 42,
                    'bindingPath' => '$.name',
                    'text' => '商品名称',
                    'missingBehavior' => 'placeholder',
                    'style' => ['color' => '#172033', 'fontSize' => 15, 'fontWeight' => 'bold'],
                ],
                [
                    'id' => 'price',
                    'type' => 'text',
                    'x' => 112,
                    'y' => 74,
                    'width' => 118,
                    'height' => 26,
                    'bindingPath' => '$.price',
                    'text' => '价格',
                    'missingBehavior' => 'placeholder',
                    'style' => ['color' => '#d92d20', 'fontSize' => 15, 'fontWeight' => 'bold'],
                ],
                [
                    'id' => 'stock',
                    'type' => 'text',
                    'x' => 14,
                    'y' => 126,
                    'width' => 180,
                    'height' => 24,
                    'bindingPath' => '$.stock',
                    'text' => '库存',
                    'missingBehavior' => 'placeholder',
                    'style' => ['color' => '#667085', 'fontSize' => 12],
                ],
                [
                    'id' => 'button',
                    'type' => 'button',
                    'x' => 224,
                    'y' => 126,
                    'width' => 72,
                    'height' => 30,
                    'text' => '查看',
                    'style' => [
                        'backgroundColor' => '#1f5eff',
                        'color' => '#ffffff',
                        'borderRadius' => 6,
                        'textAlign' => 'center',
                    ],
                ],
            ],
        ];
    }

    /**
     * @return array<string, mixed>
     */
    private function compactCanvas(
        string $label,
        string $titlePath,
        string $subtitlePath,
        string $metaPath
    ): array {
        return [
            'version' => 1,
            'width' => 320,
            'height' => 150,
            'components' => [
                [
                    'id' => 'card',
                    'type' => 'panel',
                    'x' => 0,
                    'y' => 0,
                    'width' => 320,
                    'height' => 150,
                    'style' => [
                        'backgroundColor' => '#ffffff',
                        'borderColor' => '#d9e4f2',
                        'borderRadius' => 8,
                    ],
                ],
                [
                    'id' => 'type',
                    'type' => 'text',
                    'x' => 14,
                    'y' => 16,
                    'width' => 56,
                    'height' => 22,
                    'text' => $label,
                    'style' => [
                        'color' => '#175cd3',
                        'backgroundColor' => '#eef4ff',
                        'borderRadius' => 6,
                        'fontSize' => 12,
                        'textAlign' => 'center',
                    ],
                ],
                [
                    'id' => 'title',
                    'type' => 'text',
                    'x' => 78,
                    'y' => 14,
                    'width' => 220,
                    'height' => 28,
                    'bindingPath' => $titlePath,
                    'text' => $label . '标题',
                    'missingBehavior' => 'placeholder',
                    'style' => ['color' => '#172033', 'fontSize' => 15, 'fontWeight' => 'bold'],
                ],
                [
                    'id' => 'subtitle',
                    'type' => 'text',
                    'x' => 14,
                    'y' => 62,
                    'width' => 280,
                    'height' => 26,
                    'bindingPath' => $subtitlePath,
                    'text' => '摘要信息',
                    'missingBehavior' => 'placeholder',
                    'style' => ['color' => '#667085', 'fontSize' => 13],
                ],
                [
                    'id' => 'meta',
                    'type' => 'text',
                    'x' => 14,
                    'y' => 100,
                    'width' => 280,
                    'height' => 24,
                    'bindingPath' => $metaPath,
                    'text' => '',
                    'missingBehavior' => 'hide',
                    'style' => ['color' => '#98a2b3', 'fontSize' => 12],
                ],
            ],
        ];
    }
}
