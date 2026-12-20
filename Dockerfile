ARG PHP_VERSION=8.5
FROM php:${PHP_VERSION}-fpm-alpine AS build

ENV TZ=Europe/Prague

RUN set -eux; \
    apk add --no-cache \
      tzdata \
      $PHPIZE_DEPS build-base libtool automake pkgconf re2c \
      libzip-dev zlib-dev bzip2-dev \
      libxml2-dev libxslt-dev \
      icu-dev \
      openssl-dev krb5-dev \
      curl-dev \
      gmp-dev \
      rabbitmq-c-dev \
      libmemcached-dev cyrus-sasl-dev \
      libpng-dev libjpeg-turbo-dev libwebp-dev libxpm-dev freetype-dev \
      gd-dev \
      pcre2-dev \
      sqlite-dev \
      tidyhtml-dev file-dev \
      libsodium-dev \
      libssh2-dev \
      freetds-dev \
      gettext-dev \
      gnu-libiconv-dev \
      imap-dev c-client \
      oniguruma-dev \
      ca-certificates curl wget git jq unzip zip bash \
    ; \
    if [ -e "/usr/share/zoneinfo/${TZ}" ]; then ln -sf "/usr/share/zoneinfo/${TZ}" /etc/localtime; fi; \
    echo "${TZ}" > /etc/timezone

RUN set -eux; \
    export CFLAGS="${CFLAGS:-}"; \
    export LDFLAGS="${LDFLAGS:-} -L/usr/lib"; \
    export LIBS="${LIBS:-} -liconv"; \
    docker-php-ext-configure iconv --with-iconv=/usr; \
    docker-php-ext-install -j"$(nproc)" iconv

RUN set -eux; \
    [ -e /usr/lib/libsybdb.so ] || ln -s /usr/lib/libsybdb.so.5 /usr/lib/libsybdb.so || true; \
    docker-php-ext-install -j"$(nproc)" pdo_dblib

# ctype curl dom fileinfo filter opcache pdo_sqlite session simplexml sodium xml
# are compiled into the base image (rebuilding dom fails on 8.5 - lexbor)
RUN docker-php-ext-install -j"$(nproc)" \
    bcmath bz2 calendar exif ftp gettext gmp intl mysqli \
    pcntl pdo_mysql soap tidy zip xsl

# The PHP 8.5 base image has mbstring compiled in. The 8.6 base image does not
# (docker-library/php#1654 dropped it together with PEAR), so 8.6 builds it here,
# with mbregex on the oniguruma packages already installed, as on 8.5. PHP 8.6
# only deprecates the mbregex functions when they are called.
RUN set -eux; \
    if [ "$(php -r 'echo PHP_VERSION_ID;')" -ge 80600 ]; then \
      docker-php-ext-install -j"$(nproc)" mbstring; \
    fi

RUN docker-php-ext-configure gd --with-jpeg --with-xpm --with-webp --with-freetype && \
    docker-php-ext-install -j"$(nproc)" gd

COPY --from=ghcr.io/php/pie:1.5.2-bin@sha256:a254c78b51ca34daef0541fa1cf0147385c93ba5ca799868392275d947f00fe7 /pie /usr/bin/pie

# The official IMAP repository has no composer.json, so it is not on Packagist.
# PIE installs the checksum-pinned official PECL release from a local path
# repository, with the options pecl used by default. The path repository must
# stay for later `pie install` runs to resolve; only extensions reach runtime.
# IMAP 1.0.3 does not compile on PHP 8.6. For 8.6 only, the source is the
# pinned upstream commit with 1.0.3 plus the PHP 8.6 build fix
# (php/pecl-mail-imap#23). Switch to the next IMAP release once it is published.
ARG IMAP_VERSION=1.0.3
ARG IMAP_SHA256=0c2c0b1f94f299004be996b85a424e3d11ff65ac0a3c980db3213289a4a3faaf
ARG IMAP_PHP86_COMMIT=c441c79add125f5a01f88332805221edeebe47b0
COPY build/imap/composer.json /tmp/imap-composer.json
RUN set -eux; \
    mkdir /opt/pie-imap; \
    if [ "$(php -r 'echo PHP_VERSION_ID;')" -lt 80600 ]; then \
      curl -fsSL -o /tmp/imap.tgz "https://pecl.php.net/get/imap-${IMAP_VERSION}.tgz"; \
      echo "${IMAP_SHA256}  /tmp/imap.tgz" | sha256sum -c -; \
      tar -xzf /tmp/imap.tgz -C /opt/pie-imap --strip-components=1 "imap-${IMAP_VERSION}"; \
      rm /tmp/imap.tgz; \
    else \
      git -C /opt/pie-imap init -q; \
      git -C /opt/pie-imap fetch -q --depth 1 https://github.com/php/pecl-mail-imap.git "${IMAP_PHP86_COMMIT}"; \
      git -C /opt/pie-imap checkout -q FETCH_HEAD; \
      test "$(git -C /opt/pie-imap rev-parse HEAD)" = "${IMAP_PHP86_COMMIT}"; \
      rm -rf /opt/pie-imap/.git; \
    fi; \
    sed "s/@IMAP_VERSION@/${IMAP_VERSION}/" /tmp/imap-composer.json > /opt/pie-imap/composer.json; \
    pie repository:add path /opt/pie-imap; \
    pie install --no-interaction "local/imap:${IMAP_VERSION}" --with-kerberos --with-imap-ssl; \
    rm /tmp/imap-composer.json

# PIE enables each extension itself (conf.d ini); igbinary has only an RC on Packagist.
# On PHP 8.6, only the amqp and apcu releases compile. For 8.6 only, redis uses
# its 6.4.0 release candidate, and ds, memcached, igbinary and msgpack use pinned
# upstream commits that contain the PHP 8.6 build fixes. Switch each one to its
# next release once it is published.
ARG PHP86_REDIS=phpredis/phpredis:6.4.0RC3
ARG PHP86_DS=php-ds/ext-ds:dev-master#6e9d66812b0acb9445c446b8dfb79904e0a9bc13
ARG PHP86_MEMCACHED=php-memcached/php-memcached:dev-master#f9c47538335df2040a0c2fc2a838ca65e59084fa
ARG PHP86_IGBINARY=igbinary/igbinary:dev-master#938c05d3eb953663b20f4bcc7ca5b4cafb249b52
ARG PHP86_MSGPACK=msgpack/msgpack-php:dev-master#4a6890850a9065f9a211951df4fc39c5a4c498ab
RUN set -eux; \
    redis=phpredis/phpredis; ds=php-ds/ext-ds; memcached=php-memcached/php-memcached; \
    igbinary=igbinary/igbinary:3.2.17RC1; msgpack=msgpack/msgpack-php; \
    if [ "$(php -r 'echo PHP_VERSION_ID;')" -ge 80600 ]; then \
      redis="${PHP86_REDIS}"; ds="${PHP86_DS}"; memcached="${PHP86_MEMCACHED}"; \
      igbinary="${PHP86_IGBINARY}"; msgpack="${PHP86_MSGPACK}"; \
    fi; \
    for pkg in \
      php-amqp/php-amqp "$redis" "$ds" "$memcached" \
      "$igbinary" apcu/apcu "$msgpack" \
    ; do pie install --no-interaction "$pkg"; done


FROM php:${PHP_VERSION}-fpm-alpine AS runtime

ENV LD_PRELOAD=/usr/lib/preloadable_libiconv.so.0
ENV TZ=Europe/Prague
ENV PYTHONWARNINGS="ignore:pkg_resources"

# Introduced in PHP 8.5.12.
# gd on PHP 8.6 links libwebpdemux and libwebpmux for animated WebP.
RUN set -eux; \
    cp "$PHP_INI_DIR/php.ini-production" "$PHP_INI_DIR/php.ini"; \
    php -r 'if (ini_get("memory_hard_limit_percent") === false) { fwrite(STDERR, "PHP security release required\n"); exit(1); }'; \
    apk add --no-cache \
      supervisor 'nginx>=1.30.9' dcron \
      tzdata ca-certificates bash curl \
      libzip zlib bzip2 \
      libxml2 libxslt \
      icu-libs \
      openssl krb5-libs \
      gmp \
      rabbitmq-c \
      libmemcached cyrus-sasl \
      libpng libjpeg-turbo libwebp libwebpdemux libwebpmux libxpm freetype \
      gd \
      pcre2 \
      sqlite-libs \
      tidyhtml-libs file \
      libsodium \
      libssh2 \
      freetds \
      gettext-libs \
      gnu-libiconv \
      oniguruma \
      c-client \
    ; \
    if [ -e "/usr/share/zoneinfo/${TZ}" ]; then ln -sf "/usr/share/zoneinfo/${TZ}" /etc/localtime; fi; \
    echo "${TZ}" > /etc/timezone; \
    mkdir -p /var/log/supervisor /run/nginx

COPY --from=build /usr/local/lib/php/extensions/ /usr/local/lib/php/extensions/
COPY --from=build /usr/local/etc/php/conf.d/ /usr/local/etc/php/conf.d/

COPY ./rootfs /rootfs
COPY ./entrypoint.d /entrypoint.d

# The PHP base entrypoint does not run /entrypoint.d.
RUN cp -a /rootfs/. / && \
    php -r 'if (ini_get("memory_limit") !== "256M" || ini_get("post_max_size") !== "8M" || ini_get("max_input_nesting_level") !== "4" || ini_get("session.upload_progress.enabled") !== "0" || ini_get("expose_php") !== "0" || ini_get("display_errors") !== "" || ini_get("log_errors") !== "1") { fwrite(STDERR, "PHP hardening configuration not loaded\n"); exit(1); }' && \
    php-fpm -t && nginx -t

RUN printf '%s\n' '#!/bin/sh' 'exec /usr/sbin/crond -f -l 8' > /usr/sbin/cron && chmod +x /usr/sbin/cron

RUN printf '%s\n' \
      '#!/bin/sh' \
      'set -eu' \
      'curl --fail --silent --show-error --max-time 3 http://127.0.0.1:8080/php-fpm-ping | grep -qx pong' \
      > /healthcheck && chmod +x /healthcheck

HEALTHCHECK --interval=30s --timeout=5s --start-period=20s --retries=3 CMD ["/healthcheck"]

WORKDIR /app

LABEL maintainer="Tomas Kulhanek <jsem@tomaskulhanek.cz>"
LABEL version="PHP ${PHP_VERSION}"
LABEL description="Docker image with PHP-FPM ${PHP_VERSION} on PHP Alpine image, supervisor, nginx, cron"

CMD ["supervisord","-c","/etc/supervisord.conf"]

EXPOSE 8080
