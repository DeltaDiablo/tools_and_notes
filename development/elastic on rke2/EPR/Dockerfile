ARG SOURCE_IMAGE=docker.elastic.co/package-registry/distribution:9.5.5
FROM $SOURCE_IMAGE

USER root

RUN rm -rf /packages/package-storage/*

COPY slim/package-storage/ /packages/package-storage/

USER 1000