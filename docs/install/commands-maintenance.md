# 验证与维护命令

本页收录运行状态检查、安装后补同步和测试准备命令。

## 检查后台前端产物是否存在

适用：方式三、方式四。

```bash
ls backend/public/admin/index.html
```

## 检查后端 HTTP 是否可访问

适用：方式一、方式二、方式三、方式四。

```bash
curl -I http://127.0.0.1:8080/
```

## 导入地区数据

适用：方式一、方式二、方式三、方式四。

新装时地区表为空。请从管理后台「地区管理」在线导入内置四级地区，或下载地区 SQL 并在对应的 MallBase 数据库执行。首次添加收货地址或配置地区运费前需要完成导入。后台两种方式只补充缺失编码，会保留已有地区的名称、启停状态和排序。下方维护命令按 JSON 更新同编码记录，包括名称、状态与排序，适用于需要重新同步这些字段的场景。

本地执行：

```bash
(cd backend && php think region:import)
```

Docker 执行：

```bash
docker compose -f docker-compose.dev.yml exec -T backend php think region:import
docker compose exec -T backend php think region:import
```

## 初始化 Playwright 浏览器

适用：前端 E2E 测试。

```bash
pnpm --dir frontend/admin run test:e2e:install
```

## 重启服务以加载新的 `.env`

本地 Swoole：

```bash
lsof -ti :8080 | xargs kill
(cd backend && php think swoole)
```

Docker 开发全套：

```bash
docker compose -f docker-compose.dev.yml restart backend
```

Docker 生产：

```bash
docker compose restart
```
