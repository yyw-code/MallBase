# 构建完整发布包

每个版本都可以发布完整安装包。包内包含 PHP 源码与生产依赖、Web 管理端、H5 和部署配置。

## 构建

在 Linux 或 macOS 构建机使用 Git、Python 3、PHP 与 Composer、Node.js 22、pnpm 10.28.2 和 npm。目标版本必须与选定提交里的根目录 `.version` 一致。

```bash
sh deploy/release/release.sh build-full \
  --version 1.2.3 \
  --source-ref v1.2.3 \
  --output-dir output/v1.2.3
```

省略 `--source-ref` 时使用当前 `HEAD`。脚本把指定提交导出到临时目录，在那里按锁文件安装依赖并构建前端。输出目录里的同名发布产物会保留，改用新目录可以重新构建。

## 核验与交付

生成 `mallbase-full-vX.Y.Z.zip` 及其同名 `.sha256` 校验文件。把两者一起上传到 Release。

```bash
cd output/v1.2.3
sha256sum -c mallbase-full-v1.2.3.zip.sha256
unzip mallbase-full-v1.2.3.zip
cd mallbase-v1.2.3
sha256sum -c release-files.sha256
```

macOS 上可使用 `shasum -a 256 -c` 执行同样的校验。包内 `release-manifest.json` 记录版本和源码提交，`release-files.sha256` 用于解压后逐文件核对。微信小程序仍通过微信工具单独构建和提审。

首次部署和手工更新见 [手动安装](./manual.md)，容器部署见 [生产 Docker 部署](./docker-production.md)。

## 脚本测试

```bash
sh deploy/release/tests/build-full-release-test.sh
```

测试用隔离夹具模拟 Git 源码和构建产物，验证完整包结构、文件校验、敏感配置排除和缺失前端产物时的行为。
