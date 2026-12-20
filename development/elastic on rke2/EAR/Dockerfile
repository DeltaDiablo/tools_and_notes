# FROM registry1.dso.mil/ironbank/opensource/nginx/nginx:1.30.4
FROM nginx:stable-alpine3.24
COPY repository/ /usr/share/nginx/html/
COPY web/index.html /usr/share/nginx/html/index.html
COPY web/50x.html /usr/share/nginx/html/50x.html
COPY nginx.conf /etc/nginx/conf.d/default.conf

EXPOSE 8080