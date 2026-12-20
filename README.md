# Docker PHP

PHP-FPM, Nginx, Supervisor, and cron in one Alpine-based image. Application code is expected at `/app`, with the public document root at `/app/public`.

## Published images

Images are published only to GHCR: `ghcr.io/tomas-kulhanek/docker-php` for PHP 8.5 and 8.6. Available tags are `<version>-latest` and `<version>-<full-commit-sha>`.

The unqualified `latest` tag uses PHP 8.5. The existing Docker Hub images are no longer published or updated by this repository.

PHP 8.2, 8.3, and 8.4 are no longer built. Their last `8.2-latest`, `8.3-latest`, and `8.4-latest` images stay on GHCR but receive no further updates, including security fixes.

GHCR publishing runs on every push to `main`, every Monday, and on manual dispatch. Each build pulls the current base image and fails if PHP lacks the security fixes introduced in PHP 8.5.12.

The PHP 8.6 image contains extension code that has not been released yet. Only the amqp and apcu releases compile on PHP 8.6, so the 8.6 image uses the redis 6.4.0 release candidate, and pinned upstream commits with the PHP 8.6 fixes for ds, memcached, igbinary, msgpack, and IMAP. Each one switches to a release once it is published.

## Deployment and security

- Publish only HTTP port `8080`. Nginx is the only network-facing service. PHP-FPM listens on container loopback port `9000`; do not override it to a network-facing address.
- Put application secrets outside `/app/public`. Nginx also rejects hidden files under the public document root.
- Terminate TLS at a trusted reverse proxy. Configure allowed CORS origins in the application or trusted proxy; this image does not grant cross-origin access.
- PHP uses the production `php.ini`; errors go to container stderr and are not shown in responses.
- The Docker healthcheck calls the local Nginx endpoint `/php-fpm-ping`, which verifies the web server and PHP-FPM. It does not verify application dependencies such as a database.
- Nginx limits request bodies to 1 MiB. PHP's `post_max_size` is 8 MiB, so raise the Nginx limit and review PHP upload settings if an application needs larger uploads.
- OPcache revalidates application files every two seconds, including when code is supplied through a bind mount.

## Local builds

`make print` shows the resolved tags and platforms. `make` or `make build` builds PHP 8.5 and 8.6 for `linux/amd64` and `linux/arm64`. `make push` publishes from a clean Git tree; only `main` updates the mutable `latest` tags. Other branches publish a tag containing the full commit SHA. Use `make build-8.5` or `make push-8.5` for one version.
