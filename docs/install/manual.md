# 方式一：手动安装（无 Docker）

适合低配服务器、需要完全控制 PHP / MySQL / Redis / Nginx 的场景。

## 前提

- 服务器可直接安装 PHP 8.2、MySQL 8.0、Redis 6、Nginx
- 你希望自行管理进程与系统服务
- 已准备好项目代码目录，例如 `mall-base/`
- 如需同时发布 H5，已准备 `backend/public/client`

生产部署优先下载 GitHub / 码云 Release 中的
`mallbase-full-vX.Y.Z.zip`。完整包已经包含 `backend/vendor`、Admin、H5，服务器不需要安装 Composer、Node.js 或 Docker。
直接克隆 Git 仓库属于源码安装，才需要执行下文的依赖安装和前端构建。

## 完整步骤

### 1. 安装 PHP 8.2 与扩展

#### Ubuntu / Debian

```bash
sudo apt update
sudo apt install -y software-properties-common
sudo add-apt-repository ppa:ondrej/php
sudo apt update

sudo apt install -y \
    php8.2-cli \
    php8.2-dev \
    php8.2-mysql \
    php8.2-redis \
    php8.2-mbstring \
    php8.2-gd \
    php8.2-zip \
    php8.2-intl \
    php8.2-bcmath \
    php8.2-opcache \
    php8.2-xml \
    php8.2-curl

pecl install swoole
echo "extension=swoole.so" | sudo tee /etc/php/8.2/cli/conf.d/20-swoole.ini
```

#### CentOS / RHEL / AlmaLinux

```bash
sudo dnf install -y epel-release
sudo dnf install -y https://rpms.remirepo.net/enterprise/remi-release-$(rpm -E %rhel).rpm
sudo dnf module reset php
sudo dnf module enable php:remi-8.2

sudo dnf install -y \
    php-cli \
    php-devel \
    php-mysqlnd \
    php-pecl-redis \
    php-mbstring \
    php-gd \
    php-pecl-zip \
    php-intl \
    php-bcmath \
    php-opcache \
    php-xml \
    php-curl

pecl install swoole
echo "extension=swoole.so" | sudo tee /etc/php.d/20-swoole.ini
```

#### macOS

```bash
brew install php@8.2
pecl install swoole
pecl install redis
```

验证：

```bash
php -v
php -m | grep -E "swoole|redis|pdo_mysql|gd|mbstring|zip|intl|bcmath|opcache"
```

运行 `php --ri redis` 检查 **Redis Version**，项目要求 phpredis 6.1.0 或更高版本。宝塔若默认装了 5.3.7，请为运行 MallBase 的 PHP 8.2 实例升级该扩展，并使用同一 PHP CLI 运行 Composer 和 Swoole。Redis 服务端版本与 PHP 扩展版本分别检查。

### 2. 安装 MySQL 8.0

#### Ubuntu / Debian

```bash
sudo apt install -y mysql-server
sudo systemctl start mysql
sudo systemctl enable mysql

sudo mysql -e "
CREATE DATABASE mallbase DEFAULT CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci;
CREATE USER 'mallbase'@'localhost' IDENTIFIED BY 'your_password';
GRANT ALL PRIVILEGES ON mallbase.* TO 'mallbase'@'localhost';
FLUSH PRIVILEGES;
"
```

#### CentOS / RHEL

```bash
sudo dnf install -y mysql-server
sudo systemctl start mysqld
sudo systemctl enable mysqld
```

### 3. 安装 Redis

```bash
sudo apt install -y redis-server
sudo systemctl start redis
sudo systemctl enable redis
```

验证：

```bash
redis-cli ping
```

### 4. 安装 Composer（仅源码安装）

```bash
curl -sS https://getcomposer.org/installer | php
sudo mv composer.phar /usr/local/bin/composer
composer -V
```

### 5. 部署后端

使用完整 Release ZIP 时，先校验并解压到一个空目录：

```bash
sha256sum -c mallbase-full-v1.0.0.zip.sha256
unzip mallbase-full-v1.0.0.zip
cd mallbase-v1.0.0
ls backend/vendor/autoload.php
```

macOS 可把第一条换成
`shasum -a 256 -c mallbase-full-v1.0.0.zip.sha256`。

已有站点按下文的手工更新步骤切换版本，完整包解压到独立的新目录。

只有源码安装需要执行 Composer：

```bash
cd mall-base/backend
composer install --no-dev --optimize-autoloader
```

这里是服务器手动部署场景，建议保留 `--no-dev --optimize-autoloader`：

- `--no-dev` 不安装测试、调试、代码检查等开发依赖，减少生产环境依赖体积。
- `--optimize-autoloader` 生成优化后的自动加载映射，适合生产运行。

如果是在本地开发或需要跑后端测试，请改用：

```bash
composer install
```

### 6. 构建前端（仅源码安装）

```bash
nvm install 22
nvm use 22
npm i -g pnpm

cd mall-base/frontend/admin
pnpm install
pnpm run build --filter=@vben/web-antd
```

构建前确认 `frontend/admin/apps/web-antd/.env.production` 与 Nginx 路径一致：

- `VITE_BASE=/admin/`
- `VITE_GLOB_API_URL=/admin/api`

### 7. 部署前端文件

```bash
sudo mkdir -p /var/www/mallbase/admin
sudo cp -r frontend/admin/apps/web-antd/dist/* /var/www/mallbase/admin/
```

完整 Release ZIP 已经包含 `backend/public/admin` 和
`backend/public/client`，无需再次构建。源码安装如果想走打包后的上传脚本，
参考 [upload-frontend.md](./upload-frontend.md)。

如果已经构建了 H5，同步到发布目录：

```bash
sudo mkdir -p /var/www/mallbase/client
sudo cp -r backend/public/client/. /var/www/mallbase/client/
```

### 8. 配置 Nginx

复制并调整项目自带配置：

```bash
sudo cp deploy/nginx/mallbase.conf /etc/nginx/sites-available/mallbase.conf
sudo ln -s /etc/nginx/sites-available/mallbase.conf /etc/nginx/sites-enabled/
sudo vim /etc/nginx/sites-available/mallbase.conf
sudo nginx -t
sudo systemctl reload nginx
```

完整代理规则见 [nginx-reverse-proxy.md](./nginx-reverse-proxy.md)。

### 9. 启动 Swoole

```bash
cd mall-base/backend
php think swoole
```

默认监听 `0.0.0.0:8080`。

### 10. 访问安装向导

浏览器打开 `http://your-domain/install`，按向导完成：

1. 阅读并确认网页安装协议，包括安装量、活跃与版本统计说明
2. 检测环境
3. 填写 MySQL 和 Redis 连接信息
4. 创建管理员账号
5. 可选导入演示数据

安装完成后，在管理后台「地区管理」在线导入地区数据，或下载地区 SQL 在当前业务库执行，再配置收货地址和地区运费。

如果本地安装页无法正常提交，也可以按 [cli-install.md](./cli-install.md) 使用 `php think install:auto` 执行同一套安装主流程。

### 11. 重启 Swoole

安装向导会生成 `backend/.env`，必须重启 Swoole 才能加载新配置：

```bash
lsof -ti :8080 | xargs kill
cd mall-base/backend
php think swoole
```

## 已有站点手工更新

1. 下载并核验目标版本的完整包，将其解压到新目录。保存正在运行的版本及其配置，备份数据库、`.env`、`backend/runtime/install/`、上传文件、业务存储和证书。
2. 如果旧版本曾启用在线升级，确认所有旧升级任务已经结束，停用旧 Agent 的 systemd 路径监听单元和服务。归档旧任务记录和备份。
3. 停止旧版 HTTP、队列和定时任务，将配置和业务数据复制或挂载到新目录。如果存在旧 Agent 实例配置，在启动服务前，以 PHP 运行用户导入。旧文件只应让该用户读取，可使用权限为 `0600` 的临时副本完成导入。

   ```bash
   cd /srv/mallbase-new/backend
   php think platform:import-instance /srv/mallbase-old/upgrade/config/instance.json
   ```

4. 按目标版本发布说明执行随版本提供的已有库 SQL。使用 `php think sync:permissions --preview` 核对待清理权限，再按站点部署流程同步。切换服务工作目录和 Nginx 静态资源路径，清理 Nginx 中旧的 `/upgrade/` 代理配置。
5. 启动新版进程并完成下方验证。需要回退时，将服务和静态资源指回旧版本。已执行数据库迁移的站点按该版本的回退说明恢复数据库。

Docker 站点的目录和卷交接见 [生产 Docker 部署](./docker-production.md)。

## 完成后验证

```bash
curl -I http://127.0.0.1:8080/
ls /var/www/mallbase/client/index.html
ls /var/www/mallbase/admin/index.html
```

浏览器访问：

- `/`：H5 首页
- `/install`：首次安装
- `/admin/`：安装完成后进入后台

## 常见下一步

- 查看命令导航：[commands.md](./commands.md)
- 查看常见错误：[troubleshooting.md](./troubleshooting.md)
- 调整反向代理：[nginx-reverse-proxy.md](./nginx-reverse-proxy.md)
