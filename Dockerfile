# Stage 1: Install PHP Composer dependencies (needed before Vite build for Ziggy)
FROM composer:2 AS vendor
WORKDIR /app
COPY kdm-app/composer.json kdm-app/composer.lock ./
RUN composer install \
    --no-dev \
    --no-interaction \
    --prefer-dist \
    --optimize-autoloader \
    --no-scripts \
    --ignore-platform-req=ext-pcntl

# Stage 2: Build Vue 3 + Inertia + Tailwind assets with Vite
FROM node:20-alpine AS assets
WORKDIR /app
COPY kdm-app/package.json kdm-app/package-lock.json ./
RUN npm ci
COPY kdm-app/ ./
COPY --from=vendor /app/vendor ./vendor
RUN npm run build

# Stage 3: Production PHP 8.3 + Apache runtime
FROM php:8.3-apache

RUN apt-get update \
    && apt-get install -y --no-install-recommends \
        ca-certificates \
        libzip-dev \
        libpng-dev \
        libjpeg62-turbo-dev \
        libfreetype6-dev \
        libonig-dev \
        zip \
        unzip \
    && docker-php-ext-configure gd --with-freetype --with-jpeg \
    && docker-php-ext-install pdo pdo_mysql bcmath gd zip mbstring exif \
    && a2enmod rewrite headers \
    && rm -rf /var/lib/apt/lists/*

# Point Apache DocumentRoot to Laravel's public/ directory
ENV APACHE_DOCUMENT_ROOT=/var/www/html/public
RUN sed -ri -e 's!/var/www/html!${APACHE_DOCUMENT_ROOT}!g' /etc/apache2/sites-available/*.conf \
    && sed -ri -e 's!/var/www/!${APACHE_DOCUMENT_ROOT}!g' /etc/apache2/apache2.conf /etc/apache2/conf-available/*.conf \
    && sed -i 's/AllowOverride None/AllowOverride All/g' /etc/apache2/apache2.conf \
    && echo "ServerName localhost" >> /etc/apache2/apache2.conf

WORKDIR /var/www/html
COPY kdm-app/ ./
COPY --from=vendor /app/vendor ./vendor
COPY --from=assets /app/public/build ./public/build

# Ensure writable storage & bootstrap cache directories
RUN rm -f /var/www/html/.env \
    && mkdir -p storage/framework/sessions storage/framework/views storage/framework/cache/data storage/logs bootstrap/cache \
    && php artisan package:discover --ansi \
    && chown -R www-data:www-data storage bootstrap/cache public/images

ENV PORT=10000
EXPOSE 10000

CMD ["sh", "-c", "php artisan config:clear && php artisan view:clear && sed -i \"s/<VirtualHost \\*:.*>/<VirtualHost *:${PORT}>/g\" /etc/apache2/sites-available/000-default.conf && sed -i \"s/^Listen .*/Listen ${PORT}/g\" /etc/apache2/ports.conf && apache2-foreground"]
